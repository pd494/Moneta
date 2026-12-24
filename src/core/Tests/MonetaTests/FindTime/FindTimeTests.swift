import Foundation
import Testing

@testable import Moneta
@testable import MonetaCLI

private let la = TimeZone(identifier: "America/Los_Angeles")!
private let everyDay = Set(Weekday.allCases)

private func time(_ text: String) -> Date {
    try! Date(text, strategy: .iso8601)
}

private func slots(
    _ window: (String, String), busy: [(String, String)] = [], length: Int = 30, hours: Hours = .workday,
    days: Set<Weekday> = everyDay, in zone: TimeZone = la
) -> [String] {
    FindTime.freeSlots(
        from: time(window.0), to: time(window.1), busy: busy.map { FreeBusy.Interval(start: time($0.0), end: time($0.1)) }, length: length, hours: hours, days: days, zone: zone
    ).map { "\($0.start.formatted(in: zone)) \($0.end.formatted(in: zone))" }
}

@Test func backToBackAndOverlappingEventsLeaveNoGap() {
    let free = slots(
        ("2028-03-07T00:00:00-08:00", "2028-03-08T00:00:00-08:00"),
        busy: [
            ("2028-03-07T10:00:00-08:00", "2028-03-07T11:00:00-08:00"), ("2028-03-07T11:00:00-08:00", "2028-03-07T12:00:00-08:00"),
            ("2028-03-07T11:30:00-08:00", "2028-03-07T14:00:00-08:00"), ("2028-03-07T12:30:00-08:00", "2028-03-07T13:00:00-08:00"),
        ]
    )
    #expect(free == [
        "2028-03-07T09:00:00-08:00 2028-03-07T10:00:00-08:00",
        "2028-03-07T14:00:00-08:00 2028-03-07T17:00:00-08:00",
    ])
}

@Test func slotsStartOnTheNextQuarterHour() {
    let free = slots(
        ("2028-03-07T09:07:00-08:00", "2028-03-08T00:00:00-08:00"), busy: [("2028-03-07T10:00:00-08:00", "2028-03-07T10:10:00-08:00")]
    )
    #expect(free == [
        "2028-03-07T09:15:00-08:00 2028-03-07T10:00:00-08:00",
        "2028-03-07T10:15:00-08:00 2028-03-07T17:00:00-08:00",
    ])
}

@Test func aGapShorterThanTheLengthIsDropped() {
    let busy = [("2028-03-07T09:00:00-08:00", "2028-03-07T12:00:00-08:00"), ("2028-03-07T12:45:00-08:00", "2028-03-07T17:00:00-08:00")]
    let window = ("2028-03-07T00:00:00-08:00", "2028-03-08T00:00:00-08:00")
    #expect(slots(window, busy: busy, length: 46).isEmpty)
    #expect(slots(window, busy: busy, length: 45) == ["2028-03-07T12:00:00-08:00 2028-03-07T12:45:00-08:00"])
}

@Test func daysOutsideTheChosenOnesAreSkipped() {
    let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    let free = slots(("2028-03-03T00:00:00-08:00", "2028-03-07T00:00:00-08:00"), days: weekdays)
    #expect(free == [
        "2028-03-03T09:00:00-08:00 2028-03-03T17:00:00-08:00",
        "2028-03-06T09:00:00-08:00 2028-03-06T17:00:00-08:00",
    ])
}

@Test func hoursThatWrapRunPastMidnight() {
    let night = Hours(start: 1320, end: 360)
    let free = slots(
        ("2028-03-07T01:00:00-08:00", "2028-03-08T12:00:00-08:00"), busy: [("2028-03-07T23:00:00-08:00", "2028-03-08T00:30:00-08:00")],
        hours: night
    )
    #expect(free == [
        "2028-03-07T01:00:00-08:00 2028-03-07T06:00:00-08:00",
        "2028-03-07T22:00:00-08:00 2028-03-07T23:00:00-08:00",
        "2028-03-08T00:30:00-08:00 2028-03-08T06:00:00-08:00",
    ])
}

@Test func roundTheClockHoursJoinAcrossMidnight() {
    let free = slots(
        ("2028-03-07T22:00:00-08:00", "2028-03-08T02:00:00-08:00"),
        busy: [("2028-03-07T22:00:00-08:00", "2028-03-07T23:30:00-08:00"), ("2028-03-08T00:30:00-08:00", "2028-03-08T02:00:00-08:00")],
        length: 60, hours: Hours(start: 0, end: 0)
    )
    #expect(free == ["2028-03-07T23:30:00-08:00 2028-03-08T00:30:00-08:00"])
}

@Test func theSpringForwardDayLosesAnHour() {
    let free = slots(("2028-03-12T00:00:00-08:00", "2028-03-13T00:00:00-07:00"), hours: Hours(start: 60, end: 240))
    #expect(free == ["2028-03-12T01:00:00-08:00 2028-03-12T04:00:00-07:00"])
    let skipped = slots(("2028-03-12T00:00:00-08:00", "2028-03-13T00:00:00-07:00"), hours: Hours(start: 150, end: 240))
    #expect(skipped == ["2028-03-12T03:00:00-07:00 2028-03-12T04:00:00-07:00"])
}

@Test func theFallBackDayGainsAnHour() {
    let free = slots(("2028-11-05T00:00:00-07:00", "2028-11-06T00:00:00-08:00"), hours: Hours(start: 0, end: 240))
    #expect(free == ["2028-11-05T00:00:00-07:00 2028-11-05T04:00:00-08:00"])
}

@Test func hoursReadFromStartAndEndTimes() throws {
    let hours = try #require(Hours(argument: "08:30-18:00"))
    #expect(hours.start == 510)
    #expect(hours.end == 1080)
    for bad in ["", "9-17", "09:00", "25:00-26:00", "09:60-10:00", "09:00-10:00-11:00", "a:b-c:d", "09:00-bad-17:00", "-09:00-17:00", "09:00:00-17:00"] { #expect(Hours(argument: bad) == nil) }
}

@Test func weekdaysReadFromAtLeastThreeLetters() {
    #expect(Weekday(argument: "mon") == .monday)
    #expect(Weekday(argument: "Thursday") == .thursday)
    for bad in ["m", "", "funday"] { #expect(Weekday(argument: bad) == nil) }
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
