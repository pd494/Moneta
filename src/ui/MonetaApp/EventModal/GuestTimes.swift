import Moneta
import SwiftUI

@MainActor @Observable final class GuestTimes {
    struct Search: Equatable {
        let guests: [String]
        let range: DateInterval
        let attempt: Int
    }

    private static let mostWeeks = 8
    private static let settling = Duration.milliseconds(300)

    private let event: Event
    private let own: Set<String>
    private let saved: DateInterval?
    private var found: GuestAvailability?
    private(set) var failed = false
    private var weeks = 1
    private var attempt = 0

    init(_ opened: EventStore.Opened) {
        event = opened.event
        let mine = (opened.event.attendees ?? []).filter { $0.me == true }.map(\.email)
        own = Set((mine + eventStore.loaded.calendars.filter { $0.primary == true }.map(\.id)).map { $0.lowercased() })
        saved = opened.new || opened.event.transparency == .free ? nil : DateInterval(start: opened.times.start, end: opened.times.end)
    }

    var canLookFurther: Bool { weeks < Self.mostWeeks }

    func lookFurther() { weeks += 1 }

    func retry() { attempt += 1 }

    func search(for guests: [EventForm.Guest], at start: Date) -> Search? {
        let others = guests.map(\.email).filter { !own.contains($0) }
        guard !others.isEmpty else { return nil }
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: max(start, .now))
        return Search(guests: others, range: DateInterval(start: first, end: calendar.date(byAdding: .day, value: 7 * weeks, to: first)!), attempt: attempt)
    }

    func load(_ search: Search?) async {
        failed = false
        guard let search, isPartial(search) else { return }
        do {
            try await Task.sleep(for: Self.settling)
            let answer = try await Self.availability(of: search.guests, in: search.range, on: event.account)
            guard !Task.isCancelled else { return }
            let attending = Set((event.attendees ?? []).filter { $0.responseStatus != .declined }.map { $0.email.lowercased() })
            found = saved.map { answer.freeing($0, for: attending) } ?? answer
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    func isPartial(_ search: Search) -> Bool {
        found(for: search).map { $0.range.end < search.range.end } ?? true
    }

    func verdict(_ search: Search, start: Date, end: Date, name: (String) -> String) -> GuestAvailability.Verdict? {
        guard end > .now, let found = found(for: search), found.range.start <= start, end <= found.range.end else { return nil }
        let time = DateInterval(start: start, end: end)
        return found.verdict(on: time, mine: mine(in: time, search), name: name)
    }

    func unknown(_ search: Search, name: (String) -> String) -> String? { found(for: search)?.unknown(name: name) }

    func openings(_ search: Search, start: Date, end: Date) -> [GuestAvailability.Day]? {
        guard let found = found(for: search) else { return nil }
        let range = DateInterval(start: search.range.start, end: found.range.end)
        return found.openings(for: end.timeIntervalSince(start), near: start, after: max(range.start, .now), mine: mine(in: range, search), hours: preferences.saved.workingHours, in: .current)
    }

    private func found(for search: Search) -> GuestAvailability? {
        guard let found, found.guests == search.guests, found.range.start <= search.range.start, found.range.end > search.range.start else { return nil }
        return found
    }

    private func mine(in range: DateInterval, _ search: Search) -> [DateInterval] {
        eventStore.drawn.occurrences.busy(in: range, except: event.id, skipping: Set(search.guests))
    }

    private static func availability(of guests: [String], in range: DateInterval, on account: String?) async throws -> GuestAvailability {
        #if DEBUG
        if EventStore.fixture != nil { return CardFixture.availability(of: guests, in: range) }
        #endif
        return try await moneta.findTime.on(account).availability(of: guests, in: range)
    }
}
