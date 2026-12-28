import Foundation
import Testing

@testable import Moneta

private func placed(_ text: String, _ zone: TimeZone = newYork, allDay: Bool = false) -> Placement {
    Placement(start: at(text, zone), zone: zone, allDay: allDay)
}

@Test(arguments: [
    ("RRULE:FREQ=DAILY", "2027-01-04 09:00"),
    ("RRULE:FREQ=DAILY;COUNT=5;INTERVAL=3", "2027-01-04 09:00"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", "2027-01-04 09:00"),
    ("RRULE:FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=MO,SU", "2027-01-04 09:00"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=15", "2027-01-15 09:00"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=-1", "2027-01-31 09:00"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=28,29,30,31;BYSETPOS=-1", "2027-01-31 09:00"),
    ("RRULE:FREQ=MONTHLY;BYDAY=2TH", "2027-01-14 09:00"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2027-01-29 09:00"),
    ("RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", "2027-01-29 09:00"),
    ("RRULE:FREQ=YEARLY", "2027-03-15 09:00"),
    ("RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1", "2028-02-29 09:00"),
    ("RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH", "2027-11-25 09:00"),
])
func rulesOutlookCanRepeatRoundTrip(rule: String, start: String) throws {
    let place = placed(start)
    #expect(try OutlookRecurrence(rule: rule, placement: place).rule(placement: place) == rule)
}

@Test(arguments: [
    "RRULE:FREQ=MONTHLY;BYDAY=5FR", "RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "RRULE:FREQ=MONTHLY;BYMONTHDAY=-2", "RRULE:FREQ=MONTHLY;BYDAY=MO",
    "RRULE:FREQ=MONTHLY;BYDAY=1MO,3MO", "RRULE:FREQ=YEARLY;BYMONTH=1,7", "RRULE:FREQ=YEARLY;BYDAY=20MO", "RRULE:FREQ=YEARLY;BYWEEKNO=5",
    "RRULE:FREQ=DAILY;BYHOUR=9,17", "RRULE:FREQ=HOURLY", "RRULE:FREQ=DAILY;INTERVAL=2;BYDAY=MO",
])
func rulesOutlookCannotRepeatAreRefused(rule: String) {
    #expect(throws: HTTPError.self) { try OutlookRecurrence(rule: rule, placement: placed("2027-01-04 09:00")) }
}

@Test func aPresetWithoutSelectorsTakesThemFromTheStart() throws {
    let weekly = try OutlookRecurrence(rule: "RRULE:FREQ=WEEKLY", placement: placed("2027-01-04 23:30"))
    #expect(weekly.pattern == ["type": .string("weekly"), "interval": .number(1), "daysOfWeek": .array([.string("monday")]), "firstDayOfWeek": .string("monday")])
    #expect(weekly.range == ["type": .string("noEnd"), "startDate": .string("2027-01-04"), "recurrenceTimeZone": .string("Eastern Standard Time")])
    let yearly = try OutlookRecurrence(rule: "RRULE:FREQ=YEARLY", placement: placed("2027-03-15 09:00"))
    #expect(yearly.pattern == ["type": .string("absoluteYearly"), "interval": .number(1), "dayOfMonth": .number(15), "month": .number(3)])
}

@Test(arguments: [
    ("20270315T130000Z", "2027-03-15"), ("20270315T125959Z", "2027-03-14"), ("20270316T035959Z", "2027-03-15"), ("20270110T140000Z", "2027-01-10"),
    ("20270110", "2027-01-10"),
])
func anUntilBecomesTheDayOfTheLastOccurrenceAcrossTheClockChange(until: String, day: String) throws {
    let recurrence = try OutlookRecurrence(rule: "RRULE:FREQ=DAILY;UNTIL=" + until, placement: placed("2027-01-04 09:00"))
    #expect(recurrence.range["endDate"]?.string == day)
}

@Test func anEndDateKeepsItsLastOccurrenceInTheZoneOfTheSeries() throws {
    let place = placed("2027-03-01 21:00")
    let rule = try OutlookRecurrence(rule: "RRULE:FREQ=DAILY;UNTIL=20270315T010000Z", placement: place).rule(placement: place)
    #expect(rule == "RRULE:FREQ=DAILY;UNTIL=20270315T035959Z")
    #expect(RepeatRules(lines: [rule], placement: place).slots(of: rule, through: .distantFuture).last == at("2027-03-14 21:00", newYork))
    let allDay = placed("2027-03-01", allDay: true)
    let days = "RRULE:FREQ=DAILY;UNTIL=20270315"
    #expect(try OutlookRecurrence(rule: days, placement: allDay).rule(placement: allDay) == days)
}

@Test func theThirtyFirstFallsOnTheLastDayOfShorterMonthsAsInOutlook() throws {
    let place = placed("2027-01-31 09:00")
    let rule = try OutlookRecurrence(rule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31", placement: place).rule(placement: place)
    let slots = RepeatRules(lines: [rule], placement: place).slots(of: rule, through: at("2027-05-01", newYork))
    #expect(slots == ["2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00", "2027-04-30 09:00"].map { at($0, newYork) })
}
