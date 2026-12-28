import Foundation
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

@MainActor public final class CalendarChanges: WriteQueue<CalendarChange> {
    nonisolated static let table = "calendarChange"

    public init(
        _ database: LocalDatabase, retryDelay: Duration = .seconds(30),
        send: @escaping @MainActor (CalendarChange) async throws -> Void,
        done: @escaping @MainActor (CalendarChange, (any Error)?) -> Void
    ) {
        super.init(database, table: Self.table, log: log, retryDelay: retryDelay, send: send, done: done)
        resume()
    }

    public func apply(to loaded: inout LoadedCalendars) {
        for change in ordered.map(\.value.write) {
            switch change.call {
            case .edit(let edit):
                guard let calendar = loaded.calendars.first(where: { $0.id == change.calendar && $0.account == change.account }) else { continue }
                loaded.replace(calendar.applying(edit))
            case .remove: loaded.drop(change.calendar, of: change.account)
            }
        }
    }

    public func confirm(_ sent: Set<Int>, by arrival: Events.Arrival) -> Bool {
        let confirmed = entries.filter { sent.contains($0.key) && arrival.settles($0.value.write) }.keys
        confirmed.forEach(remove)
        return !confirmed.isEmpty
    }

    public func withdrawRemoval(of calendar: String) -> Bool {
        guard let id = ordered.first(where: { $0.value.write.calendar == calendar && $0.value.write.removes && !$0.value.sent && $0.value.call == nil })?.key
        else { return false }
        remove(id)
        return true
    }

    public func forget(_ calendar: String) {
        for (id, entry) in entries where entry.write.calendar == calendar { remove(id) }
    }

    override func keepsTrying(_ id: Int, after error: any Error) -> Bool {
        if isOffline(error) { return true }
        guard let status = (error as? HTTPError)?.status, status >= 500 || [408, 429].contains(status) else { return false }
        return countFailure(of: id)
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
