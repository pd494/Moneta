import Foundation
import Testing

@testable import Moneta

private let calendar = Calendar(identifier: .gregorian)
private let zone = TimeZone(identifier: "America/Los_Angeles")!

@Test(arguments: ["FREQ=DAILY", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE", "FREQ=MONTHLY;BYDAY=3TH", "FREQ=MONTHLY;BYDAY=-1FR", "FREQ=MONTHLY;BYMONTHDAY=15", "FREQ=YEARLY"])
func aRepeatKeepsItsMeaningWhenSpoken(rule: String) throws {
    let spoken = try #require(Repeat(rule: rule).spoken(in: calendar))
    #expect(Repeat(spoken)?.rule == rule)
}

@Test func aSpokenRepeatEndsWhenItSays() {
    let last = Calendar.gregorian(zone).date(from: DateComponents(year: 2027, month: 3, day: 1))!
    #expect(RepeatEnd(.never, in: zone) == .never)
    #expect(RepeatEnd(.afterOccurrences(4), in: zone) == .after(4))
    #expect(RepeatEnd(.afterDate(last), in: zone) == .on(DateComponents(year: 2027, month: 3, day: 1)))
}

@Test func aSpokenDateWithoutATimeIsADay() throws {
    let day = DateComponents(year: 2027, month: 1, day: 4)
    #expect(Due(day, in: zone) == .day(day))
    let timed = DateComponents(year: 2027, month: 1, day: 4, hour: 17, minute: 30)
    let due = try #require(Due(timed, in: zone))
    #expect(due == .at(Calendar.gregorian(zone).date(from: timed)!))
    #expect(due.spoken(in: zone) == timed)
}

@Test func aSpokenRepeatThatCannotBeKeptIsRefused() {
    let weekdays = Calendar.RecurrenceRule.Weekday.every
    #expect(Repeat(Calendar.RecurrenceRule(calendar: calendar, frequency: .hourly)) == nil)
    #expect(Repeat(Calendar.RecurrenceRule(calendar: calendar, frequency: .monthly, weekdays: [weekdays(.monday)], setPositions: [1])) == nil)
    #expect(Repeat(Calendar.RecurrenceRule(calendar: calendar, frequency: .yearly, months: [3], daysOfTheMonth: [3]))?.rule == "FREQ=YEARLY")
    #expect(Repeat(Calendar.RecurrenceRule(calendar: calendar, frequency: .daily, weekdays: [weekdays(.monday), weekdays(.friday)]))?.rule == "FREQ=WEEKLY;BYDAY=MO,FR")
}

@Test func anEventKeepsTheEndOfASpokenRepeat() throws {
    let spoken = try #require(Repeat(rule: "FREQ=DAILY").spoken(in: calendar, until: .after(5)))
    var edit = EventEdit()
    #expect(edit.follow(spoken, in: zone) && edit.recurrence == ["RRULE:FREQ=DAILY"] && edit.ends == .after(5))
}

@Test func anEventSpotReadsBackFromItsText() {
    let spot = EventSpot(event: "a_1", calendar: "me", account: "x", start: Date(timeIntervalSince1970: 1_800_000_000))
    #expect(EventSpot(text: spot.text) == spot)
    #expect(EventSpot(text: "nothing") == nil)
}
