import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

@MainActor public final class CalendarWrites: WriteQueue<EventWrite> {
    nonisolated static let table = "eventWrite"
    private static let longestOutage: TimeInterval = 3600
    private static let longestLag: TimeInterval = 30

    public init(
        _ database: LocalDatabase, retryDelay: Duration = .seconds(30),
        send: @escaping @MainActor (EventWrite) async throws -> Void,
        done: @escaping @MainActor (EventWrite, (any Error)?) -> Void
    ) {
        super.init(database, table: Self.table, log: log, retryDelay: retryDelay, send: send, done: done)
    }

    public var changes: [LoadedCalendars.Change] { ordered.map(\.value.write.change) }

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

    public func confirm(_ sent: Set<Int>, by arrival: Events.Arrival, at now: Date = .now) -> Bool {
        var finished = false
        for id in sent {
            guard var entry = entries[id] else { continue }
            let change = entry.write.change
            let overdue = now.timeIntervalSince(entry.sentAt) >= Self.longestLag
            for source in change.sources.subtracting(entry.confirmed) where arrival.settles(source) {
                if arrival.shows(change, in: source) || overdue && !entry.unseen.insert(source).inserted { entry.confirmed.insert(source) }
            }
            entries[id] = entry
            if change.sources.isSubset(of: entry.confirmed) {
                for (earlier, old) in ordered where earlier < id && sent.contains(earlier) && old.write.change.isReplaced(by: change) { remove(earlier) }
                remove(id)
                finished = true
            }
        }
        return finished
    }

    override func waits(_ write: EventWrite, for earlier: EventWrite) -> Bool { earlier.change.overlaps(write.change) }

    override func keepsTrying(_ id: Int, after error: any Error) -> Bool {
        if isUnreachable(error) { return true }
        if isOffline(error) {
            guard entries[id] != nil else { return false }
            let since = entries[id]?.failingSince ?? .now
            entries[id]?.failingSince = since
            return Date.now.timeIntervalSince(since) < Self.longestOutage
        }
        guard let error = error as? HTTPError, error.status >= 500 else { return false }
        return countFailure(of: id)
    }

    override func drop(_ id: Int) {
        guard let entry = entries[id] else { return }
        var dropped = [entry.write.change]
        remove(id)
        for (key, next) in ordered where key > id && dropped.contains(where: next.write.change.overlaps) {
            next.call?.cancel()
            remove(key)
            dropped.append(next.write.change)
        }
    }
}

extension Events.Arrival {
    fileprivate func shows(_ change: LoadedCalendars.Change, in source: LoadedCalendars.Source) -> Bool {
        guard case .changes(let events, let deleted, _, _) = self else { return true }
        let ids = deleted.union(events.map(\.id))
        let added = change.added.filter { $0.source == source }
        let changed = added.isEmpty ? change.removed.filter { $0.source == source } : added
        let whole = changed.filter { $0.recurringEventId == nil }
        return (whole.isEmpty ? changed : whole).allSatisfy { ids.contains($0.id) || ids.contains($0.recurringEventId ?? "") }
    }

    fileprivate func settles(_ source: LoadedCalendars.Source) -> Bool {
        switch self {
        case .accounts(let ids):
            source.account != PhoneCalendars.account && !ids.contains { $0 == source.account }
        case .unavailable:
            false
        case .calendars(let listed, let account):
            source.account == account && !listed.contains { $0.id == source.calendar }
        case .events(_, let calendar, let account), .changes(_, _, let calendar, let account):
            source == LoadedCalendars.Source(account: account, calendar: calendar)
        }
    }
}
