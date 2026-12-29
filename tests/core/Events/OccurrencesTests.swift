import Foundation
import Testing

@testable import Moneta

private func repeating(_ start: String, _ rules: String...) throws -> Event {
    let lines = rules.map { #""\#($0)""# }.joined(separator: ",")
    let (from, to) = (timed(start + " 09:00", losAngeles), timed(start + " 10:00", losAngeles))
    return try decode(Event.self, #"{"id":"s","start":\#(from),"end":\#(to),"recurrence":[\#(lines)]}"#)
}

private func instance(original: String, start: String? = nil, cancelled: Bool = false) throws -> Event {
    let originalTime = #"{"dateTime":"\#(original)"}"#
    let time = start.map { timed($0, losAngeles) } ?? originalTime
    let status = cancelled ? "cancelled" : "confirmed"
    return try decode(Event.self, #"""
        {"id":"s_x","status":"\#(status)","recurringEventId":"s","originalStartTime":\#(originalTime),"start":\#(time),"end":\#(time)}
        """#)
}

private func starts(_ items: [Event], _ from: String, _ to: String, zone: TimeZone = losAngeles) -> [String] {
    let occurrences = Occurrences(items, zone: zone)
    return occurrences.occurrences(in: DateInterval(start: at(from, zone), end: at(to, zone))).map(occurrences.event).map {
        if case .day(let day) = $0.start { day.text } else { $0.start.instant(in: zone).formatted(.iso8601) }
    }
}

@Test func aWeeklySeriesRepeatsEveryMonday() throws {
    let weekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO")
    #expect(starts([weekly], "2026-12-14", "2027-01-01") == ["2026-12-14T17:00:00Z", "2026-12-21T17:00:00Z", "2026-12-28T17:00:00Z"])
}

@Test func aWeekOneHundredYearsAheadHasItsMonday() throws {
    let weekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO")
    #expect(starts([weekly], "2126-12-08", "2126-12-15") == ["2126-12-09T17:00:00Z"])
}

@Test func untilEndsADailySeries() throws {
    let daily = try repeating("2027-01-01", "RRULE:FREQ=DAILY;UNTIL=20270105T170000Z")
    #expect(starts([daily], "2027-01-01", "2027-01-10").map { $0.prefix(10) } == ["2027-01-01", "2027-01-02", "2027-01-03", "2027-01-04", "2027-01-05"])
}

@Test func countEndsASeries() throws {
    let counted = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;COUNT=3;BYDAY=MO,WE")
    #expect(starts([counted], "2026-12-01", "2027-01-01").map { $0.prefix(10) } == ["2026-12-14", "2026-12-16", "2026-12-21"])
}

@Test func theSecondTuesdayOfEachMonth() throws {
    let monthly = try repeating("2027-01-12", "RRULE:FREQ=MONTHLY;BYDAY=2TU")
    #expect(starts([monthly], "2027-01-01", "2027-05-01").map { $0.prefix(10) } == ["2027-01-12", "2027-02-09", "2027-03-09", "2027-04-13"])
}

@Test func theThirtyFirstSkipsShortMonths() throws {
    let monthly = try repeating("2027-01-31", "RRULE:FREQ=MONTHLY;BYMONTHDAY=31")
    #expect(starts([monthly], "2027-01-01", "2027-04-01").map { $0.prefix(10) } == ["2027-01-31", "2027-03-31"])
}

@Test func aLeapDayRepeatsOnlyInLeapYears() throws {
    let yearly = try repeating("2028-02-29", "RRULE:FREQ=YEARLY")
    #expect(starts([yearly], "2028-01-01", "2033-01-01").map { $0.prefix(10) } == ["2028-02-29", "2032-02-29"])
}

@Test func exdateRemovesAnOccurrence() throws {
    let weekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO", "EXDATE;TZID=America/Los_Angeles:20261221T090000")
    #expect(starts([weekly], "2026-12-14", "2027-01-01").map { $0.prefix(10) } == ["2026-12-14", "2026-12-28"])
}

@Test func aMovedInstanceShowsOnItsNewDate() throws {
    let weekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO")
    let moved = try instance(original: "2026-12-21T17:00:00Z", start: "2026-12-22 14:00")
    #expect(starts([weekly, moved], "2026-12-20", "2026-12-27") == ["2026-12-22T22:00:00Z"])
}

@Test func aCancelledInstanceIsHidden() throws {
    let weekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO")
    let cancelled = try instance(original: "2026-12-28T17:00:00Z", cancelled: true)
    #expect(starts([weekly, cancelled], "2026-12-27", "2027-01-03").isEmpty)
}

@Test(arguments: [losAngeles, kolkata])
func anAllDaySeriesKeepsItsDateInEveryZone(zone: TimeZone) throws {
    let weekly = try decode(Event.self, #"{"id":"s","start":{"date":"2026-12-18"},"end":{"date":"2026-12-19"},"recurrence":["RRULE:FREQ=WEEKLY"]}"#)
    #expect(starts([weekly], "2026-12-24", "2026-12-27", zone: zone) == ["2026-12-25"])
}

@Test func aSeriesKeepsItsWallClockTimeAcrossDaylightSaving() throws {
    let weekly = try repeating("2027-03-08", "RRULE:FREQ=WEEKLY;BYDAY=MO")
    #expect(starts([weekly], "2027-03-08", "2027-03-16") == ["2027-03-08T17:00:00Z", "2027-03-15T16:00:00Z"])
}

@Test func warmingAFarWeekKeepsTheNearWeekRight() async throws {
    let occurrences = Occurrences([try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO")], zone: losAngeles)
    let week = DateInterval(start: at("2026-12-14", losAngeles), end: at("2026-12-21", losAngeles))
    let before = occurrences.occurrences(in: week)
    await occurrences.warm(around: DateInterval(start: at("2076-12-14", losAngeles), end: at("2076-12-21", losAngeles))).value
    #expect(occurrences.occurrences(in: week) == before)
    #expect(before.map(occurrences.event).map(\.id) == ["s_20261214T170000Z"])
}

@Test func aTimeThatDaylightSavingSkipsHappensAnHourLaterAndUsesACount() throws {
    let daily = try decode(Event.self, #"{"id":"s","start":\#(timed("2027-03-12 02:30", losAngeles)),"end":\#(timed("2027-03-12 03:00", losAngeles)),"recurrence":["RRULE:FREQ=DAILY;COUNT=4"]}"#)
    #expect(starts([daily], "2027-03-12", "2027-03-20") == ["2027-03-12T10:30:00Z", "2027-03-13T10:30:00Z", "2027-03-14T10:30:00Z", "2027-03-15T09:30:00Z"])
}

@Test func exruleRemovesTheWeekends() throws {
    let weekdays = try repeating("2027-01-04", "RRULE:FREQ=DAILY", "EXRULE:FREQ=WEEKLY;BYDAY=SA,SU")
    #expect(starts([weekdays], "2027-01-04", "2027-01-18").map { $0.prefix(10) } == [
        "2027-01-04", "2027-01-05", "2027-01-06", "2027-01-07", "2027-01-08", "2027-01-11", "2027-01-12", "2027-01-13", "2027-01-14", "2027-01-15",
    ])
}

@Test func byhourMakesAnOccurrenceAtEachHour() throws {
    let twice = try repeating("2027-01-04", "RRULE:FREQ=DAILY;COUNT=3;BYHOUR=9,17")
    #expect(starts([twice], "2027-01-04", "2027-01-10") == ["2027-01-04T17:00:00Z", "2027-01-05T01:00:00Z", "2027-01-05T17:00:00Z"])
}

@Test func aLongCountReachesItsLastOccurrence() throws {
    let rare = try repeating("2027-01-04", "RRULE:FREQ=DAILY;INTERVAL=365;COUNT=300")
    let last = Calendar.gregorian(losAngeles).date(byAdding: .day, value: 299 * 365, to: at("2027-01-04 09:00", losAngeles))!
    let occurrences = Occurrences([rare], zone: losAngeles)
    #expect(occurrences.occurrences(in: DateInterval(start: last - 86_400, end: last + 86_400 * 400)).map(\.start) == [last])
}

@Test func aCountedRuleThatNeverMatchesShowsOnlyItsStart() throws {
    let never = try repeating("2027-01-04", "RRULE:FREQ=DAILY;BYMONTH=2;BYMONTHDAY=30;COUNT=2")
    #expect(starts([never], "2027-01-01", "2027-03-01") == ["2027-01-04T17:00:00Z"])
}

@Test func everyOtherWeekStaysOnItsWeeksAHundredYearsAhead() throws {
    let biweekly = try repeating("2026-12-14", "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO")
    #expect(starts([biweekly], "2126-12-08", "2126-12-22") == ["2126-12-16T17:00:00Z"])
}

@Test func anEarlierRdateStillShows() throws {
    let series = try repeating("2027-06-01", "RRULE:FREQ=WEEKLY;COUNT=2", "RDATE:20270101T170000Z")
    #expect(starts([series], "2027-01-01", "2027-01-02") == ["2027-01-01T17:00:00Z"])
}

@Test func aYearlyMonthDayRepeatsInEveryMonth() throws {
    let yearly = try repeating("2027-01-15", "RRULE:FREQ=YEARLY;BYMONTHDAY=15;COUNT=3")
    #expect(starts([yearly], "2027-01-01", "2028-01-01").map { $0.prefix(10) } == ["2027-01-15", "2027-02-15", "2027-03-15"])
    let rules = RepeatRules(lines: ["RRULE:FREQ=YEARLY;BYMONTHDAY=15"], placement: Placement(start: at("2027-01-15", losAngeles), zone: losAngeles, allDay: false))
    #expect(Occurrences.compile(rules) == nil)
}

@Test(arguments: [losAngeles, kolkata, london])
func theFastPathMatchesTheRepeatRules(zone: TimeZone) throws {
    let shapes = [
        "FREQ=DAILY", "FREQ=WEEKLY", "FREQ=WEEKLY;BYDAY=MO,WE,FR", "FREQ=WEEKLY;WKST=SU;BYDAY=SU,SA", "FREQ=MONTHLY",
        "FREQ=MONTHLY;BYMONTHDAY=31", "FREQ=MONTHLY;BYMONTHDAY=-1", "FREQ=MONTHLY;BYDAY=2TU", "FREQ=MONTHLY;BYDAY=-1FR",
        "FREQ=MONTHLY;BYDAY=5SA", "FREQ=YEARLY",
    ]
    let limits = ["", ";INTERVAL=2", ";INTERVAL=3;COUNT=20", ";UNTIL=20270320T000000Z"]
    let firsts = ["2026-01-31 02:30", "2027-03-14 02:30", "2027-11-07 01:30", "2028-02-29 09:00", "2026-10-25 00:00"]
    let windows = [
        ("2027-03-07", "2027-03-21"), ("2027-10-31", "2027-11-14"), ("2028-02-20", "2028-03-10"),
        ("2126-03-01", "2126-04-01"), ("2126-10-25", "2126-11-15"),
    ]
    for shape in shapes {
        for limit in limits {
            for (index, first) in firsts.enumerated() {
                let start = at(index % 2 == 0 ? first : String(first.prefix(10)), zone)
                let placement = Placement(start: start, zone: zone, allDay: index % 2 == 1)
                let rules = RepeatRules(lines: ["RRULE:" + shape + limit], placement: placement).countedAsUntil()
                let fast = try #require(Occurrences.compile(rules), "\(shape + limit)")
                for (from, to) in windows {
                    let (from, through) = (at(from, zone), at(to, zone))
                    #expect(Set(fast(from, through)) == rules.occurrences(from: from, through: through), "\(shape + limit) \(first) \(from)")
                }
            }
        }
    }
}

@Test func eventsAtTheSameTimeKeepTheirOrderWhenOneIsSavedAgain() throws {
    let events = try ["a", "b", "c"].map { id in
        try decode(Event.self, #"{"id":"\#(id)","start":{"dateTime":"2027-01-05T17:00:00Z"},"end":{"dateTime":"2027-01-05T18:00:00Z"}}"#)
    }
    let day = DateInterval(start: at("2027-01-05", newYork), duration: 86_400)
    for order in [[0, 1, 2], [1, 2, 0], [2, 0, 1]] {
        let occurrences = Occurrences(order.map { events[$0] }, zone: newYork)
        #expect(occurrences.occurrences(in: day).map { occurrences.event($0).id } == ["a", "b", "c"])
    }
}
