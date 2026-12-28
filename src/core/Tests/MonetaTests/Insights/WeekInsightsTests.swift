import Foundation
import Testing

@testable import Moneta

private func week(_ events: [Event], in calendars: Set<String> = ["work", "home"]) -> WeekInsights {
    let calendar = Calendar.gregorian(newYork)
    let days = (0..<7).map { calendar.adding(days: $0, to: at("2041-03-04", newYork)) }
    return WeekInsights(Occurrences(events, zone: newYork), days: days, calendar: calendar, calendars: calendars)
}

@Test func aWeekCountsRepeatsAndComparesWithTheWeekBefore() throws {
    let result = week([
        try booked("weekly", "2041-02-25 09:00", "2041-02-25 10:00", #""recurrence":["RRULE:FREQ=WEEKLY"],"# + party("accepted", "sam@example.com")),
        try booked("once", "2041-03-06 09:00", "2041-03-06 11:30", party("accepted", "sam@example.com", "kim@example.com")),
        try booked("before", "2041-02-26 09:00", "2041-02-26 13:00", party("accepted", "sam@example.com")),
    ])
    #expect(result.meetingHours == 3.5)
    #expect(result.previousMeetingHours == 5)
    #expect(result.oneOnOneHours == 1 && result.groupHours == 2.5)
    #expect(result.meetingHoursByDay == [1, 0, 2.5, 0, 0, 0, 0])
    #expect(result.people.map(\.email) == ["sam@example.com", "kim@example.com"])
}

@Test func aWeekCrossesADaylightSavingChangeAndSplitsMeetingsAtMidnight() throws {
    let result = week([try booked("late", "2041-03-09 23:00", "2041-03-10 03:00", party("accepted", "sam@example.com"))])
    #expect(result.meetingHours == 3)
    #expect(result.meetingHoursByDay == [0, 0, 0, 0, 0, 1, 2])
}

@Test func aWeekSlicesAllYourTimeByColorAndOnlyInYourCalendars() throws {
    let result = week([
        try slot("alone", "09:00", "12:00"),
        try slot("overlap", "11:00", "13:00", party("accepted", "sam@example.com")),
        try slot("own color", "14:00", "15:30", #""colorId":"5""#),
        try slot("home", "16:00", "17:00", in: "home"),
        try slot("unanswered", "18:00", "19:00", #""colorId":"6","# + party("needsAction", "sam@example.com")),
        try slot("colleague", "09:00", "17:00", in: "sam@example.com"),
        try slot("focus", "20:00", "21:00", #""colorId":"9","eventType":"focusTime""#),
    ])
    #expect(result.slices.map(\.hours) == [4, 1.5, 1, 1])
    #expect(Set(result.slices.map { $0.colorId ?? $0.calendar }) == ["work", "5", "9", "home"])
    #expect(result.meetingHours == 2 && result.focusHours == 1)
}

@Test func anEmptyWeekHasNoSlices() {
    let result = week([])
    #expect(result.slices.isEmpty && result.people.isEmpty && result.meetingHours == 0 && result.meetingHoursByDay.count == 7)
}
