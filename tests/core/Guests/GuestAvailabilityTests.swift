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

private let week = DateInterval(start: clock(3, 0), end: clock(10, 0))

private func availability(_ busy: [String: [DateInterval]], guests: [String]? = nil) -> GuestAvailability {
    GuestAvailability(of: guests ?? busy.keys.sorted(), in: week, busy: busy)
}

private func texts(_ days: [GuestAvailability.Day]) -> [String] {
    days.flatMap(\.times).map { time in
        let start = Calendar.gregorian(la).dateComponents([.day, .hour, .minute], from: time.start)
        return "\(start.day!) \(start.hour!):\(start.minute!)"
    }
}

@Test func openingsStartWithTheTimeClosestToTheChosenOne() {
    let days = availability(["sam": [span(3, 14, 15)]]).openings(for: 3600, near: clock(3, 14), after: clock(3, 0), mine: [], in: la)
    #expect(texts(Array(days.prefix(1))) == ["3 13:0", "3 15:0", "3 12:0"])
    #expect(days[1].start == clock(6, 0))
    #expect(texts([days[1]]) == ["6 14:0", "6 13:0", "6 15:0"])
}

@Test func openingsAvoidEveryoneAndThePast() {
    let days = availability(["jo": [span(3, 9, 12)], "sam": [span(3, 13, 15)]])
        .openings(for: 3600, near: clock(3, 9), after: clock(3, 11, 50), mine: [span(3, 12, 13)], in: la)
    #expect(texts([days[0]]) == ["3 15:0", "3 16:0"])
}

@Test func openingsStayInWorkingHoursOnWeekdays() {
    let days = availability(["sam": []]).openings(for: 1800, near: clock(3, 20), after: clock(3, 0), mine: [], in: la)
    #expect(days.map(\.start) == [3, 6, 7, 8, 9].map { clock($0, 0) })
    #expect(texts([days[0]]) == ["3 16:30", "3 16:0", "3 15:30"])
    #expect(days.flatMap(\.times).allSatisfy { $0.duration == 1800 })
}

@Test func anEventLongerThanTheWorkdayHasNoOpenings() {
    #expect(availability(["sam": []]).openings(for: 9 * 3600, near: clock(3, 9), after: clock(3, 0), mine: [], in: la).isEmpty)
    #expect(availability(["sam": []]).openings(for: 3600, near: clock(3, 9), after: clock(20, 0), mine: [], in: la).isEmpty)
}

@Test(arguments: [
    ([], "Everyone is free"), (["sam"], "Sam is busy"), (["me"], "You're busy"), (["me", "sam"], "You and Sam are busy"),
    (["jo", "sam"], "Jo and Sam are busy"), (["me", "jo", "sam"], "You and 2 others are busy"),
])
func theVerdictSaysWhoIsBusy(people: [String], text: String) {
    let guests = Dictionary(uniqueKeysWithValues: ["jo", "sam"].map { ($0, people.contains($0) ? [span(3, 9, 10)] : []) })
    let verdict = availability(guests).verdict(on: span(3, 9, 10), mine: people.contains("me") ? [span(3, 8, 11)] : [], name: \.capitalized)
    #expect(verdict.text == text)
    #expect((verdict.busy == nil) == people.isEmpty)
}

@Test func aMeetingThatOnlyTouchesTheTimeDoesNotBlockIt() {
    let verdict = availability(["sam": [span(3, 8, 9), span(3, 10, 11)]]).verdict(on: span(3, 9, 10), mine: [span(3, 10, 12)], name: \.capitalized)
    #expect(verdict.busy == nil)
}

@Test func anUnseenCalendarIsNamedAndNeverCalledFree() {
    func text(_ busy: [String: [DateInterval]], _ guests: [String], mine: [DateInterval] = []) -> String {
        availability(busy, guests: guests).verdict(on: span(3, 9, 10), mine: mine, name: \.capitalized).text
    }
    #expect(text([:], ["jo"]) == "Can't see Jo's calendar")
    #expect(text([:], ["jo"], mine: [span(3, 9, 10)]) == "You're busy. Can't see Jo's calendar")
    #expect(text(["sam": []], ["jo", "sam"]) == "Can't see Jo's calendar. Everyone else is free")
    #expect(text(["sam": [span(3, 9, 10)]], ["jo", "sam"]) == "Sam is busy. Can't see Jo's calendar")
    #expect(text([:], ["jo", "sam", "priya"]) == "Can't see calendars for Jo, Sam and Priya")
}

@Test func theEditedEventDoesNotBlockItsOwnGuests() {
    let saved = availability(["jo": [span(3, 9, 12)], "sam": [span(3, 10, 11)]]).freeing(span(3, 10, 11), for: ["jo", "sam", "stranger"])
    #expect(saved == availability(["jo": [span(3, 9, 10), span(3, 11, 12)], "sam": []]))
    #expect(availability(["jo": [span(3, 10, 11)]]).freeing(span(3, 10, 11), for: []) == availability(["jo": [span(3, 10, 11)]]))
}

@Test func aCalendarGoogleRefusesOrLeavesOutIsUnseen() throws {
    let reply = try decode(FreeBusy.self, #"""
        {"calendars":{"Sam@example.com":{"busy":[{"start":"2028-03-03T17:00:00Z","end":"2028-03-03T18:00:00Z"}]},
        "jo@example.com":{"errors":[{"domain":"global","reason":"notFound"}],"busy":[]}}}
        """#)
    let guests = ["sam@example.com", "jo@example.com", "team@example.com"]
    let verdict = GuestAvailability(of: guests, in: week, replies: [reply]).verdict(on: span(3, 9, 10), mine: [], name: { $0 })
    #expect(verdict.text == "sam@example.com is busy. Can't see calendars for jo@example.com and team@example.com")
}

@Test func myBusyTimesSkipTheEditedEventFreeTimeAndDeclinedInvites() throws {
    func event(_ id: String, _ hour: Int, _ more: String = "", calendar: String = "me@example.com") throws -> Event {
        var event = try decode(Event.self, """
            {"id":"\(id)","start":{"dateTime":"2028-03-03T\(hour):00:00Z"},"end":{"dateTime":"2028-03-03T\(hour + 1):00:00Z"}\(more)}
            """)
        event.calendar = calendar
        return event
    }
    let occurrences = Occurrences([
        try event("kept", 17), try event("edited", 18), try event("free", 19, #","transparency":"transparent""#),
        try event("declined", 20, #","attendees":[{"email":"me@example.com","self":true,"responseStatus":"declined"}]"#),
        try event("theirs", 21, calendar: "Sam@example.com"),
        try event("daily", 22, #","recurrence":["RRULE:FREQ=DAILY"]"#),
    ], zone: la)
    let range = DateInterval(start: clock(3, 0), end: clock(5, 0))
    #expect(occurrences.busy(in: range, except: "edited", skipping: ["sam@example.com"]) == [span(3, 9, 10), span(3, 14, 15), span(4, 14, 15)])
    #expect(occurrences.busy(in: range, except: "daily_20280303T220000Z", skipping: ["sam@example.com"]) == [span(3, 9, 10), span(3, 10, 11), span(4, 14, 15)])
}

@Test func openingsFollowMyOwnWorkingHours() {
    let days = availability(["sam": []]).openings(for: 3600, near: clock(4, 9), after: clock(3, 0), mine: [], hours: WorkingHours(start: 600, end: 720, days: [7]), in: la)
    #expect(texts(days) == ["4 10:0", "4 11:0"])
}

@Test func freeTimesAreTheGapsBetweenEventsLongEnoughToOffer() {
    let busy = [span(3, 10, 11), span(3, 15, 17), DateInterval(start: clock(6, 9), end: clock(6, 16, 45)), span(7, 0, 24)]
    let range = DateInterval(start: clock(3, 9, 20), end: clock(8, 0))
    let days = WorkingHours().free(in: range, busy: busy, atLeast: 30, zone: la)
    #expect(days == [GuestAvailability.Day(start: clock(3, 0), times: [DateInterval(start: clock(3, 9, 30), end: clock(3, 10)), span(3, 11, 15)])])
}
