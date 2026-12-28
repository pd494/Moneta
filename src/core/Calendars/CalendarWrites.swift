import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

@MainActor public final class CalendarWrites {
    private struct Entry {
        let write: EventWrite
        var unconfirmed: Set<LoadedCalendars.Source>
        var unseen: Set<LoadedCalendars.Source> = []
        var call: Task<Void, Never>?
        var sent = false
        var held = false
        var failures = 0
        var failingSince: Date?
        var resting = false
    }

    private static let failureLimit = 5
    private static let longestOutage: TimeInterval = 3600

    private var entries: [Int: Entry] = [:]
    private var last = 0
    private var retry: Task<Void, Never>?
    private let queue: DatabaseQueue
    private let retryDelay: Duration
    private let send: @MainActor (EventWrite) async throws -> Void
    private let done: @MainActor (EventWrite, (any Error)?) -> Void

    public init(
        _ database: LocalDatabase, retryDelay: Duration = .seconds(30),
        send: @escaping @MainActor (EventWrite) async throws -> Void,
        done: @escaping @MainActor (EventWrite, (any Error)?) -> Void
    ) {
        queue = database.queue
        self.retryDelay = retryDelay
        self.send = send
        self.done = done
        readUnfinished()
    }

    nonisolated static func createTable(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE eventWrite (id INTEGER PRIMARY KEY, data BLOB NOT NULL, sent BOOLEAN NOT NULL DEFAULT FALSE)")
    }

    public var changes: [LoadedCalendars.Change] { entries.keys.sorted().compactMap { entries[$0]?.write.change } }

    public var hasUnsent: Bool { entries.values.contains { !$0.sent } }

    public var sent: Set<Int> { Set(entries.filter(\.value.sent).keys) }

    @discardableResult public func add(_ write: EventWrite, heldFor delay: Duration? = nil) -> Int {
        last += 1
        let id = last
        entries[id] = Entry(write: write, unconfirmed: write.change.sources, held: delay != nil)
        save { try $0.execute(sql: "INSERT INTO eventWrite (id, data) VALUES (?, ?)", arguments: [id, try JSONEncoder().encode(write)]) }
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
        for (id, entry) in entries.sorted(by: { $0.key < $1.key }) {
            guard !entry.sent, !entry.held, !entry.resting, entry.call == nil, !waits(id, entry.write.change) else { continue }
            entries[id]?.call = Task { await attempt(id, entry.write) }
        }
    }

    public func releaseHeld() {
        for id in entries.keys { entries[id]?.held = false }
        resume()
    }

    public func withdraw(_ id: Int) -> Bool {
        guard let entry = entries[id], !entry.sent, entry.call == nil else { return false }
        remove(id)
        resume()
        return true
    }

    public func confirm(_ sent: Set<Int>, by arrival: Events.Arrival) -> Bool {
        var confirmed = false
        for id in sent {
            guard var entry = entries[id] else { continue }
            for source in entry.unconfirmed where arrival.settles(source) {
                if arrival.mentions(entry.write.change) || !entry.unseen.insert(source).inserted { entry.unconfirmed.remove(source) }
            }
            entries[id] = entry
            if entry.unconfirmed.isEmpty {
                remove(id)
                confirmed = true
            }
        }
        return confirmed
    }

    public func finishSending(within limit: Duration) async {
        let deadline = ContinuousClock.now + limit
        while entries.contains(where: { $0.value.call != nil }), .now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    public func reload() {
        readUnfinished()
        resume()
    }

    public func stop() {
        retry?.cancel()
        retry = nil
        entries.values.forEach { $0.call?.cancel() }
        entries = [:]
    }

    private func waits(_ id: Int, _ change: LoadedCalendars.Change) -> Bool {
        entries.contains { $0.key < id && !$0.value.sent && $0.value.write.change.overlaps(change) }
    }

    private func attempt(_ id: Int, _ write: EventWrite) async {
        do {
            try await send(write)
            guard !Task.isCancelled else { return }
            entries[id]?.call = nil
            entries[id]?.sent = true
            save { try $0.execute(sql: "UPDATE eventWrite SET sent = TRUE WHERE id = ?", arguments: [id]) }
            done(write, nil)
            resume()
        } catch {
            guard !Task.isCancelled else { return }
            entries[id]?.call = nil
            guard keepsTrying(id, after: error) else {
                drop(id)
                done(write, error)
                return resume()
            }
            log.info("Keeping a change to send later: \(error.localizedDescription)")
            retryLater()
        }
    }

    private func keepsTrying(_ id: Int, after error: any Error) -> Bool {
        if isUnreachable(error) || isSignedOut(error) { return true }
        guard var entry = entries[id] else { return false }
        if isOffline(error) {
            let since = entry.failingSince ?? .now
            entry.failingSince = since
            entries[id] = entry
            return Date.now.timeIntervalSince(since) < Self.longestOutage
        }
        guard let error = error as? HTTPError, error.status >= 500 else { return false }
        entry.failures += 1
        entry.resting = true
        entries[id] = entry
        return entry.failures < Self.failureLimit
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

    private func drop(_ id: Int) {
        guard let entry = entries[id] else { return }
        var dropped = [entry.write.change]
        remove(id)
        for (key, next) in entries.sorted(by: { $0.key < $1.key }) where key > id && dropped.contains(where: next.write.change.overlaps) {
            next.call?.cancel()
            remove(key)
            dropped.append(next.write.change)
        }
    }

    private func remove(_ id: Int) {
        entries[id] = nil
        save { try $0.execute(sql: "DELETE FROM eventWrite WHERE id = ?", arguments: [id]) }
    }

    private func readUnfinished() {
        do {
            for row in try queue.read({ try Row.fetchAll($0, sql: "SELECT id, data, sent FROM eventWrite") }) {
                let id: Int = row["id"]
                guard entries[id] == nil else { continue }
                last = max(last, id)
                do {
                    let write = try JSONDecoder().decode(EventWrite.self, from: row["data"])
                    entries[id] = Entry(write: write, unconfirmed: write.change.sources, sent: row["sent"])
                } catch {
                    log.error("Dropped an unreadable change: \(error.localizedDescription)")
                    remove(id)
                }
            }
        } catch {
            log.error("Reading unsent changes failed: \(error.localizedDescription)")
        }
    }

    private func save(_ update: @escaping @Sendable (Database) throws -> Void) {
        queue.asyncWrite(update) { _, result in
            if case .failure(let error) = result { log.error("Saving an unsent change failed: \(error.localizedDescription)") }
        }
    }
}

extension Events.Arrival {
    fileprivate func mentions(_ change: LoadedCalendars.Change) -> Bool {
        guard case .changes(let events, let deleted, _, _) = self else { return true }
        let ids = deleted.union(events.map(\.id))
        return (change.removed + change.added).contains { ids.contains($0.id) || ids.contains($0.recurringEventId ?? "") }
    }

    fileprivate func settles(_ source: LoadedCalendars.Source) -> Bool {
        switch self {
        case .accounts(let ids):
            !ids.contains { $0 == source.account }
        case .unavailable:
            false
        case .calendars(let listed, let account):
            source.account == account && !listed.contains { $0.id == source.calendar }
        case .events(_, let calendar, let account), .changes(_, _, let calendar, let account):
            source == LoadedCalendars.Source(account: account, calendar: calendar)
        }
    }
}
