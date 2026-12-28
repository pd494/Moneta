import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "calendars")

public struct CalendarChange: Codable, Sendable {
    public enum Call: Codable, Sendable {
        case edit(CalendarEdit), remove(CalendarRemoval)
    }

    public let calendar: String
    public let account: String?
    public let call: Call

    public init(_ calendar: CalendarListEntry, _ call: Call) {
        self.calendar = calendar.id
        account = calendar.account
        self.call = call
    }

    public func send(to calendars: Calendars) async throws {
        let calendars = calendars.on(account)
        switch call {
        case .edit(let edit): try await calendars.edit(calendar, edit)
        case .remove(let removal):
            do {
                switch removal {
                case .delete: try await calendars.delete(calendar)
                case .unsubscribe: try await calendars.unsubscribe(calendar)
                }
            } catch where Events.gone(error) {}
        }
    }

    fileprivate var removes: Bool {
        if case .remove = call { true } else { false }
    }
}

@MainActor public final class CalendarChanges {
    private struct Entry {
        let id: Int
        let change: CalendarChange
        var sent = false
        var failures = 0
    }

    private static let failureLimit = 5

    private var entries: [Entry] = []
    private var last = 0
    private var sending: Task<Void, Never>?
    private var current: Int?
    private var retry: Task<Void, Never>?
    private var resting = false
    private let queue: DatabaseQueue
    private let retryDelay: Duration
    private let send: @MainActor (CalendarChange) async throws -> Void
    private let done: @MainActor (CalendarChange, (any Error)?) -> Void

    public init(
        _ database: LocalDatabase, retryDelay: Duration = .seconds(30),
        send: @escaping @MainActor (CalendarChange) async throws -> Void,
        done: @escaping @MainActor (CalendarChange, (any Error)?) -> Void
    ) {
        queue = database.queue
        self.retryDelay = retryDelay
        self.send = send
        self.done = done
        reload()
    }

    nonisolated static func createTable(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE calendarChange (id INTEGER PRIMARY KEY, data BLOB NOT NULL, sent BOOLEAN NOT NULL DEFAULT FALSE)")
    }

    public var hasUnsent: Bool { entries.contains { !$0.sent } }

    public var sent: Set<Int> { Set(entries.filter(\.sent).map(\.id)) }

    public func add(_ change: CalendarChange) {
        last += 1
        let id = last
        entries.append(Entry(id: id, change: change))
        save { try $0.execute(sql: "INSERT INTO calendarChange (id, data) VALUES (?, ?)", arguments: [id, try JSONEncoder().encode(change)]) }
        resume()
    }

    public func apply(to loaded: inout LoadedCalendars) {
        for change in entries.map(\.change) {
            switch change.call {
            case .edit(let edit):
                guard let calendar = loaded.calendars.first(where: { $0.id == change.calendar && $0.account == change.account }) else { continue }
                loaded.replace(calendar.applying(edit))
            case .remove: loaded.drop(change.calendar, of: change.account)
            }
        }
    }

    public func resume() {
        guard sending == nil, !resting, hasUnsent else { return }
        sending = Task {
            while !Task.isCancelled, let entry = entries.first(where: { !$0.sent }), await attempt(entry) {}
            if !Task.isCancelled { sending = nil }
        }
    }

    public func confirm(_ sent: Set<Int>, by arrival: Events.Arrival) -> Bool {
        let confirmed = entries.filter { sent.contains($0.id) && arrival.settles($0.change) }
        for entry in confirmed { remove(entry.id) }
        return !confirmed.isEmpty
    }

    public func withdrawRemoval(of calendar: String) -> Bool {
        guard let entry = entries.first(where: { $0.change.calendar == calendar && $0.change.removes && !$0.sent && $0.id != current }) else { return false }
        remove(entry.id)
        return true
    }

    public func finishSending(within limit: Duration = .seconds(20)) async {
        let deadline = ContinuousClock.now + limit
        while sending != nil, .now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    public func forget(_ calendar: String) {
        for entry in entries where entry.change.calendar == calendar { remove(entry.id) }
    }

    public func stop() {
        sending?.cancel()
        sending = nil
        retry?.cancel()
        retry = nil
        resting = false
        current = nil
        entries = []
    }

    public func reload() {
        do {
            for row in try queue.read({ try Row.fetchAll($0, sql: "SELECT id, data, sent FROM calendarChange ORDER BY id") }) {
                let id: Int = row["id"]
                last = max(last, id)
                guard !entries.contains(where: { $0.id == id }) else { continue }
                do {
                    entries.append(Entry(id: id, change: try JSONDecoder().decode(CalendarChange.self, from: row["data"]), sent: row["sent"]))
                } catch {
                    log.error("Dropped an unreadable calendar change: \(error.localizedDescription)")
                    remove(id)
                }
            }
        } catch {
            log.error("Reading unsent calendar changes failed: \(error.localizedDescription)")
        }
        resume()
    }

    private func attempt(_ entry: Entry) async -> Bool {
        current = entry.id
        do {
            try await send(entry.change)
            guard !Task.isCancelled else { return false }
            current = nil
            if let index = entries.firstIndex(where: { $0.id == entry.id }) { entries[index].sent = true }
            save { try $0.execute(sql: "UPDATE calendarChange SET sent = TRUE WHERE id = ?", arguments: [entry.id]) }
            done(entry.change, nil)
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            current = nil
            if keeps(entry.id, after: error) {
                log.info("Keeping a calendar change to send later: \(error.localizedDescription)")
                retryLater()
                return false
            }
            remove(entry.id)
            done(entry.change, error)
            return true
        }
    }

    private func keeps(_ id: Int, after error: any Error) -> Bool {
        if isOffline(error) || isSignedOut(error) { return true }
        guard let status = (error as? HTTPError)?.status, status >= 500 || [408, 429].contains(status),
            let index = entries.firstIndex(where: { $0.id == id })
        else { return false }
        entries[index].failures += 1
        resting = entries[index].failures < Self.failureLimit
        return resting
    }

    private func retryLater() {
        guard retry == nil else { return }
        retry = Task {
            try? await Task.sleep(for: retryDelay)
            guard !Task.isCancelled else { return }
            retry = nil
            resting = false
            resume()
        }
    }

    private func remove(_ id: Int) {
        entries.removeAll { $0.id == id }
        save { try $0.execute(sql: "DELETE FROM calendarChange WHERE id = ?", arguments: [id]) }
    }

    private func save(_ update: @escaping @Sendable (Database) throws -> Void) {
        queue.asyncWrite(update) { _, result in
            if case .failure(let error) = result { log.error("Saving a calendar change failed: \(error.localizedDescription)") }
        }
    }
}

extension Events.Arrival {
    fileprivate func settles(_ change: CalendarChange) -> Bool {
        switch self {
        case .accounts(let ids): !ids.contains { $0 == change.account }
        case .calendars(_, let account): account == change.account
        case .unavailable, .events, .changes: false
        }
    }
}
