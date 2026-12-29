import Foundation
import Testing

@testable import Moneta

private let la = TimeZone(identifier: "America/Los_Angeles")!

private func clock(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    Calendar.gregorian(la).date(from: DateComponents(year: 2028, month: 3, day: day, hour: hour, minute: minute))!
}

private func span(_ day: Int, _ from: Int, _ to: Int) -> DateInterval {
    DateInterval(start: clock(day, from), end: clock(day, to))
}

@Test func busyTimesSkipFreeTimeAndDeclinedInvites() throws {
    func event(_ id: String, _ hour: Int, _ more: String = "") throws -> Event {
        try decode(Event.self, """
            {"id":"\(id)","start":{"dateTime":"2028-03-03T\(hour):00:00Z"},"end":{"dateTime":"2028-03-03T\(hour + 1):00:00Z"}\(more)}
            """)
    }
    let occurrences = Occurrences([
        try event("kept", 17), try event("free", 19, #","transparency":"transparent""#),
        try event("declined", 20, #","attendees":[{"email":"me@example.com","self":true,"responseStatus":"declined"}]"#),
        try event("daily", 22, #","recurrence":["RRULE:FREQ=DAILY"]"#),
    ], zone: la)
    let range = DateInterval(start: clock(3, 0), end: clock(5, 0))
    #expect(occurrences.busy(in: range) == [span(3, 9, 10), span(3, 14, 15), span(4, 14, 15)])
}

@Test func freeTimesAreTheGapsBetweenEventsLongEnoughToOffer() {
    let busy = [span(3, 10, 11), span(3, 15, 17), DateInterval(start: clock(6, 9), end: clock(6, 16, 45)), span(7, 0, 24)]
    let range = DateInterval(start: clock(3, 9, 20), end: clock(8, 0))
    let days = WorkingHours().free(in: range, busy: busy, atLeast: 30, zone: la)
    #expect(days == [FreeDay(start: clock(3, 0), times: [DateInterval(start: clock(3, 9, 30), end: clock(3, 10)), span(3, 11, 15)])])
}
