import Foundation

struct SharedEvents {
    private struct Slot: Hashable {
        let uid: String
        let original: Date?
    }

    private let events: [Event]
    private let accounts: [String?]
    private let writable: Set<String>
    private let unavailable: Set<String?>

    init(_ events: [Event], accounts: [String?], writable: Set<String>, unavailable: Set<String?>) {
        self.events = events
        self.accounts = accounts
        self.writable = writable
        self.unavailable = unavailable
    }

    var shownOnce: [Event] {
        let copies = Dictionary(grouping: events.filter { $0.iCalUID != nil }, by: { $0.iCalUID! })
            .filter { _, copies in copies.contains { $0.account != copies[0].account } }
        guard !copies.isEmpty else { return events }
        let series = copies.compactMapValues { best($0.filter { $0.recurrence?.isEmpty == false })?.account }
        let singles = Dictionary(grouping: copies.values.joined().filter { series[$0.iCalUID!] == nil }, by: slot).compactMapValues { best($0)?.account }
        return events.filter { event in
            guard let uid = event.iCalUID, copies[uid] != nil else { return true }
            return event.account == (series[uid] ?? singles[slot(event)] ?? nil)
        }
    }

    private func slot(_ event: Event) -> Slot {
        Slot(uid: event.iCalUID!, original: event.originalStartTime?.instant(in: .gmt))
    }

    private func best(_ copies: [Event]) -> Event? {
        copies.min { rank($0) < rank($1) }
    }

    private func rank(_ event: Event) -> (Int, Int, Int, Int) {
        let changeable = event.canChange && writable.contains(event.calendar ?? "")
        return (unavailable.contains(event.account) ? 1 : 0, event.declined ? 1 : 0, changeable ? 0 : 1, accounts.firstIndex(of: event.account) ?? accounts.count)
    }
}
