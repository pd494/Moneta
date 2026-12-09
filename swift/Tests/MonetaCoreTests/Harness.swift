import Foundation
@testable import MonetaCore
import Testing

struct Harness {
    static let zurich = TimeZone(identifier: "Europe/Zurich")!
    static let primary = FakeCalendarProvider.primary.id
    static let team = CalendarEntry(
        id: CalendarID(account: FakeCalendarProvider.account, remote: "team"),
        name: "Team", timeZone: zurich, access: .writer, isPrimary: false
    )
    static let tenth = try! Date("2026-12-10T08:00:00Z", strategy: .iso8601)
    static let week = DateInterval(start: tenth.addingTimeInterval(-86_400), duration: 7 * 86_400)

    let fake: FakeCalendarProvider
    let moneta: Moneta

    init() async throws {
        fake = try FakeCalendarProvider(file: nil, calendars: [FakeCalendarProvider.primary, Self.team])
        moneta = try await Moneta.open(store: Store(file: nil), provider: fake)
    }

    static func draft(at start: Date = tenth, in calendar: CalendarID = primary) throws -> EventDraft {
        EventDraft(calendar: calendar, title: "Demo", time: .timed(try TimedRange(start: start, end: start + 1800, zone: zurich)))
    }

    func create(_ draft: EventDraft? = nil) async throws -> EventID {
        let receipt = try await moneta.send(.event(.create(draft ?? Self.draft())))
        return try #require(receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first)
    }

    @discardableResult
    func edit(_ id: EventID, _ change: @escaping @Sendable (inout Event) -> Void) async throws -> Receipt {
        try await moneta.send(.event(.edit(.event(id), change)))
    }

    func agenda(_ range: DateInterval = week) async throws -> [Occurrence] {
        try #require(await moneta.agenda(in: range).first { _ in true }).occurrences
    }
}
