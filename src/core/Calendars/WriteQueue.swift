import Foundation
import GRDB
import os

@MainActor public class WriteQueue<Write: Codable & Sendable> {
    struct Entry {
        let write: Write
        var call: Task<Void, Never>?
        var sent = false
        var sentAt = Date.distantPast
        var held = false
        var failures = 0
        var failingSince: Date?
        var resting = false
        var confirmed: Set<LoadedCalendars.Source> = []
        var unseen: Set<LoadedCalendars.Source> = []
    }

    private let table: String
    private let log: Logger
    private let database: LocalDatabase
    private let retryDelay: Duration
    private let send: @MainActor (Write) async throws -> Void
    private let done: @MainActor (Write, (any Error)?) -> Void
    private var last = 0
    private var retry: Task<Void, Never>?
    var entries: [Int: Entry] = [:]

    init(
        _ database: LocalDatabase, table: String, log: Logger, retryDelay: Duration,
        send: @escaping @MainActor (Write) async throws -> Void, done: @escaping @MainActor (Write, (any Error)?) -> Void
    ) {
        self.table = table
        self.log = log
        self.database = database
        self.retryDelay = retryDelay
        self.send = send
        self.done = done
        readUnfinished()
    }

    nonisolated static func createTable(_ name: String, in db: Database) throws {
        try db.execute(sql: "CREATE TABLE \(name) (id INTEGER PRIMARY KEY, data BLOB NOT NULL, sent BOOLEAN NOT NULL DEFAULT FALSE)")
    }

    func waits(_ write: Write, for earlier: Write) -> Bool { true }

    func keepsTrying(_ id: Int, after error: any Error) -> Bool { false }

    func drop(_ id: Int) { remove(id) }

    var ordered: [(key: Int, value: Entry)] { entries.sorted { $0.key < $1.key } }

    public var hasUnsent: Bool { entries.values.contains { !$0.sent } }

    public var sent: Set<Int> { Set(entries.filter(\.value.sent).keys) }

    @discardableResult public func add(_ write: Write, heldFor delay: Duration? = nil) -> Int {
        last += 1
        let id = last
        entries[id] = Entry(write: write, held: delay != nil)
        save("INSERT INTO \(table) (id, data) VALUES (?, ?)") { [id, try JSONEncoder().encode(write)] }
        if let delay {
            Task {
                try? await Task.sleep(for: delay)
                entries[id]?.held = false
                resume()
            }
        }
        resume()
        return id
    }

    public func resume() {
        let unsent = ordered.filter { !$0.value.sent }
        for (id, entry) in unsent where !entry.held && !entry.resting && entry.call == nil {
            guard !unsent.contains(where: { $0.key < id && waits(entry.write, for: $0.value.write) }) else { continue }
            entries[id]?.call = Task { await attempt(id, entry.write) }
        }
    }

    public func finishSending(within limit: Duration = .seconds(20)) async {
        let deadline = ContinuousClock.now + limit
        while entries.contains(where: { $0.value.call != nil }), .now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    public func reload() {
        if last > 0 { database.queue.writeWithoutTransaction { _ in } }
        readUnfinished()
        resume()
    }

    public func stop() {
        retry?.cancel()
        retry = nil
        entries.values.forEach { $0.call?.cancel() }
        entries = [:]
    }

    func remove(_ id: Int) {
        entries[id] = nil
        save("DELETE FROM \(table) WHERE id = ?") { [id] }
    }

    func countFailure(of id: Int) -> Bool {
        guard var entry = entries[id] else { return false }
        entry.failures += 1
        entry.resting = true
        entries[id] = entry
        return entry.failures < 5
    }

    private func attempt(_ id: Int, _ write: Write) async {
        do {
            try await send(write)
            guard !Task.isCancelled else { return }
            entries[id]?.call = nil
            entries[id]?.sent = true
            entries[id]?.sentAt = .now
            save("UPDATE \(table) SET sent = TRUE WHERE id = ?") { [id] }
            done(write, nil)
            resume()
        } catch {
            guard !Task.isCancelled else { return }
            entries[id]?.call = nil
            guard isSignedOut(error) || keepsTrying(id, after: error) else {
                drop(id)
                done(write, error)
                return resume()
            }
            log.info("Keeping a change to send later: \(error.localizedDescription)")
            retryLater()
        }
    }

    private func retryLater() {
        guard retry == nil else { return }
        retry = Task {
            try? await Task.sleep(for: retryDelay)
            guard !Task.isCancelled else { return }
            retry = nil
            for id in entries.keys { entries[id]?.resting = false }
            resume()
        }
    }

    private func readUnfinished() {
        do {
            for row in try database.read({ [table] in try Row.fetchAll($0, sql: "SELECT id, data, sent FROM \(table)") }) {
                let id: Int = row["id"]
                guard entries[id] == nil else { continue }
                last = max(last, id)
                do {
                    entries[id] = Entry(write: try JSONDecoder().decode(Write.self, from: row["data"]), sent: row["sent"])
                } catch {
                    log.error("Dropped an unreadable change: \(error.localizedDescription)")
                    remove(id)
                }
            }
        } catch {
            log.error("Reading unsent changes failed: \(error.localizedDescription)")
        }
    }

    private func save(_ sql: String, _ arguments: @escaping @Sendable () throws -> StatementArguments) {
        database.queue.asyncWrite { try $0.execute(sql: sql, arguments: arguments()) } completion: { [log] _, result in
            if case .failure(let error) = result { log.error("Saving an unsent change failed: \(error.localizedDescription)") }
        }
    }
}
