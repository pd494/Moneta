import Foundation
import Testing

@testable import MonetaCLI

private let la = TimeZone(identifier: "America/Los_Angeles")!

private func time(_ text: String) -> Date {
    try! Date(text, strategy: .iso8601)
}

private let friday11Dec = time("2026-12-11T10:00:00-08:00")

@Test(arguments: [
    ("friday", "2026-12-18T00:00:00-08:00", "2026-12-19T00:00:00-08:00"),
    ("tomorrow", "2026-12-12T00:00:00-08:00", "2026-12-13T00:00:00-08:00"),
    ("2027-01-05", "2027-01-05T00:00:00-08:00", "2027-01-06T00:00:00-08:00"),
    ("tomorrow 9am", "2026-12-12T09:00:00-08:00", "2026-12-12T09:00:00-08:00"),
    ("Dec 3 at 2pm", "2026-12-03T14:00:00-08:00", "2026-12-03T14:00:00-08:00"),
    ("2027-01-05T09:00:00Z", "2027-01-05T01:00:00-08:00", "2027-01-05T01:00:00-08:00"),
    ("2027-01-05T09:00:00+05:30", "2027-01-04T19:30:00-08:00", "2027-01-04T19:30:00-08:00"),
    ("2027-01-05T09:00:00-08:00", "2027-01-05T09:00:00-08:00", "2027-01-05T09:00:00-08:00"),
])
func aDateOnlyEndIncludesTheWholeDay(text: String, start: String, end: String) async throws {
    #expect(try await date(text, in: la, now: friday11Dec).formatted(in: la) == start)
    #expect(try await endDate(text, in: la, now: friday11Dec).formatted(in: la) == end)
}

@Test func anUnreadableDateThrows() async {
    await #expect(throws: (any Error).self) { try await date("not a date", in: la) }
}
