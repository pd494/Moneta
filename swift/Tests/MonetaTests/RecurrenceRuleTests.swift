import Foundation
import Testing

@testable import Moneta

let london = TimeZone(identifier: "Europe/London")!
let kolkata = TimeZone(identifier: "Asia/Kolkata")!

func place(_ text: String, _ zone: TimeZone = losAngeles, allDay: Bool = false) -> Placement {
    Placement(start: at(text, zone), zone: zone, allDay: allDay)
}

func edited(
    _ lines: [String], from old: Placement, to new: Placement? = nil, _ configure: (inout EventEdit) -> Void = { _ in }
) throws -> (lines: [String], start: Date) {
    var edit = EventEdit()
    configure(&edit)
    return try editRules(lines, from: old, to: new ?? old, edit)
}

@Test func countReplacesTheOldEndAndKeepsTheOtherParts() throws {
    let rule = ["RRULE:FREQ=WEEKLY;WKST=SU;INTERVAL=2;BYDAY=MO,WE;COUNT=10"]
    let result = try edited(rule, from: place("2026-12-14 09:00")) { $0.count = 4 }
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;COUNT=4;WKST=SU;INTERVAL=2;BYDAY=MO,WE"])
}

@Test(arguments: [
    (place("2026-12-14 09:00"), at("2026-12-14 09:00", losAngeles), "UNTIL=20261214T165959Z"),
    (place("2026-12-14 09:00"), at("2026-10-30 09:00", losAngeles), "UNTIL=20261030T155959Z"),
    (place("2026-12-14", allDay: true), at("2026-12-14", losAngeles), "UNTIL=20261213"),
    (place("2026-12-14", kolkata, allDay: true), at("2026-12-14", kolkata), "UNTIL=20261213"),
])
func untilEndsTheSeriesOneSecondOrOneDayBeforeTheBoundary(old: Placement, boundary: Date, expected: String) throws {
    let result = try edited(["RRULE:FREQ=WEEKLY;UNTIL=20270601T000000Z;BYDAY=MO"], from: old) { $0.until = boundary }
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;" + expected + ";BYDAY=MO"])
}

@Test func everyDaysCountAndUntilReplaceTheExistingParts() throws {
    let rule = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=6;INTERVAL=2", "EXDATE:20310310T093000Z"]
    let old = place("2031-01-06 09:00")
    let ends = at("2031-03-02", losAngeles)
    let kept = "EXDATE:20310310T093000Z"
    #expect(try edited(rule, from: old) { $0.count = 10 }.lines == ["RRULE:FREQ=WEEKLY;COUNT=10;BYDAY=MO;INTERVAL=2", kept])
    #expect(try edited(rule, from: old) { $0.until = ends }.lines == ["RRULE:FREQ=WEEKLY;UNTIL=20310302T075959Z;BYDAY=MO;INTERVAL=2", kept])
    #expect(try edited(rule, from: old) { $0.every = 1; $0.days = ["TU", "TH"] }.lines == ["RRULE:FREQ=WEEKLY;COUNT=6;BYDAY=TU,TH", kept])
    #expect(try edited(rule, from: old) { $0.every = 3 }.lines == ["RRULE:FREQ=WEEKLY;INTERVAL=3;BYDAY=MO;COUNT=6", kept])
}

@Test func optionsOnAnEventWithoutARuleFail() {
    #expect(throws: HTTPError.self) { try edited([], from: place("2031-01-06 09:00")) { $0.count = 3 } }
}

@Test func anEmptyRecurrenceStopsTheSeriesAndDropsEveryLine() throws {
    let rule = ["RRULE:FREQ=DAILY", "EXDATE:20310310T093000Z", "RDATE:20310320T093000Z"]
    #expect(try edited(rule, from: place("2031-01-06 09:00")) { $0.recurrence = [] }.lines == [])
}

@Test func aGivenRuleReplacesTheRuleButKeepsTheExdates() throws {
    let rule = ["RRULE:FREQ=DAILY;COUNT=9", "EXDATE;TZID=America/Los_Angeles:20310108T090000"]
    let result = try edited(rule, from: place("2031-01-06 09:00")) { $0.recurrence = ["RRULE:FREQ=DAILY;COUNT=5"]; $0.count = 7 }
    #expect(result.lines == ["RRULE:FREQ=DAILY;COUNT=7", "EXDATE:20310108T170000Z"])
}

@Test(arguments: [
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2026-12-25", "2026-12-24", "RRULE:FREQ=MONTHLY;BYDAY=4TH"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2027-01-29", "2027-01-28", "RRULE:FREQ=MONTHLY;BYDAY=-1TH"),
    ("RRULE:FREQ=MONTHLY;BYDAY=4TH", "2027-01-28", "2027-01-29", "RRULE:FREQ=MONTHLY;BYDAY=-1FR"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR", "2026-12-14", "2026-12-15", "RRULE:FREQ=WEEKLY;BYDAY=TU,TH,SA"),
    ("RRULE:FREQ=WEEKLY;BYDAY=SU", "2026-12-13", "2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO", "2026-12-14", "2026-12-13", "RRULE:FREQ=WEEKLY;BYDAY=SU"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=15", "2026-12-15", "2026-12-17", "RRULE:FREQ=MONTHLY;BYMONTHDAY=17"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=31", "2026-12-31", "2027-01-01", "RRULE:FREQ=MONTHLY;BYMONTHDAY=1"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "2026-12-15", "2026-12-17", "RRULE:FREQ=MONTHLY;BYMONTHDAY=1,17"),
    ("RRULE:FREQ=DAILY;COUNT=5", "2026-12-14", "2026-12-15", "RRULE:FREQ=DAILY;COUNT=5"),
])
func movingTheStartShiftsWeekdaysMonthDaysAndMonths(rule: String, from: String, to: String, expected: String) throws {
    let result = try edited([rule], from: place(from), to: place(to))
    #expect(result.lines == [expected])
    #expect(result.start == at(to, losAngeles))
}

@Test func theDayChangeIsReadInTheOldZoneAndTheNewZone() throws {
    let rules = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"]
    let old = place("2031-01-13 20:30")
    let sameInstant = Placement(start: old.start, zone: kolkata, allDay: false)
    #expect(try edited(rules, from: old, to: sameInstant).lines == ["RRULE:FREQ=WEEKLY;BYDAY=TU;COUNT=4"])
    #expect(try edited(rules, from: old, to: place("2031-01-13 20:30", kolkata)).lines == rules)
}

@Test func exdatesKeepTheirSlotWhenTheSeriesMovesFromNewYorkToLondonAcrossTheClockChange() throws {
    let rule = ["RRULE:FREQ=DAILY;COUNT=10", "EXDATE;TZID=America/New_York:20310310T090000,20310305T090000"]
    let result = try edited(rule, from: place("2031-03-03 09:00", newYork), to: place("2031-03-03 09:00", london))
    #expect(result.lines == ["RRULE:FREQ=DAILY;COUNT=10", "EXDATE:20310305T090000Z,20310310T090000Z"])
}

@Test func exdatesFollowTheSameInstantWhenOnlyTheZoneChanges() throws {
    let rule = ["RRULE:FREQ=DAILY;COUNT=10", "EXDATE:20310126T170000Z"]
    let old = place("2031-01-06 09:00")
    let result = try edited(rule, from: old, to: Placement(start: old.start, zone: kolkata, allDay: false))
    #expect(result.lines == rule)
}

@Test func exdatesMoveByTheSameWallClockAsTheStart() throws {
    let rule = ["RRULE:FREQ=WEEKLY;BYDAY=MO", "EXDATE;TZID=America/Los_Angeles:20261214T090000,20261221T090000", "RDATE:20261220T170000Z"]
    let result = try edited(rule, from: place("2026-12-07 09:00"), to: place("2026-12-08 10:30"))
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;BYDAY=TU", "RDATE:20261220T170000Z", "EXDATE:20261215T183000Z,20261222T183000Z"])
}

@Test func anAllDaySeriesMadeTimedWritesItsDateExdatesAsTimedExdates() throws {
    let rule = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "EXDATE;VALUE=DATE:20310120"]
    let result = try edited(rule, from: place("2031-01-06", allDay: true), to: place("2031-01-06 09:00"))
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "EXDATE:20310120T170000Z"])
}

@Test func aTimedSeriesMadeAllDayWritesItsExdatesAsDates() throws {
    let rule = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "EXDATE:20310120T170000Z"]
    let result = try edited(rule, from: place("2031-01-06 09:00"), to: place("2031-01-06", allDay: true))
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "EXDATE;VALUE=DATE:20310120"])
}

@Test func anAllDaySeriesMovedByDaysKeepsDateExdatesOnTheirSlots() throws {
    let rule = ["RRULE:FREQ=WEEKLY;BYDAY=MO", "EXDATE;VALUE=DATE:20310120"]
    let result = try edited(rule, from: place("2031-01-06", allDay: true), to: place("2031-01-07", allDay: true))
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;BYDAY=TU", "EXDATE;VALUE=DATE:20310121"])
}

@Test func excludingAddsSlotsOnceInOrderInTheFormOfTheSeries() throws {
    let rule = ["RRULE:FREQ=DAILY;COUNT=6", "EXDATE:20310311T093000Z"]
    let old = place("2031-03-07 02:30")
    let slots = [at("2031-03-11 02:30", losAngeles), at("2031-03-08 02:30", losAngeles)]
    let result = try edited(rule, from: old) { $0.excluding = slots }
    #expect(result.lines == ["RRULE:FREQ=DAILY;COUNT=6", "EXDATE:20310308T103000Z,20310311T093000Z"])
    let allDay = try edited(["RRULE:FREQ=WEEKLY;COUNT=4"], from: place("2031-01-06", allDay: true)) { $0.excluding = [at("2031-01-27", losAngeles)] }
    #expect(allDay.lines == ["RRULE:FREQ=WEEKLY;COUNT=4", "EXDATE;VALUE=DATE:20310127"])
}

@Test func exdatesReadGoogleUTCAndDateForms() {
    let lines = [
        "RRULE:FREQ=DAILY", "EXDATE;TZID=America/New_York:20310308T023000,20310309T023000", "EXDATE:20310310T093000Z", "EXDATE;VALUE=DATE:20310311",
    ]
    #expect(
        excludedDates(lines, in: losAngeles)
            == [at("2031-03-08 02:30", newYork), at("2031-03-09 02:30", newYork), at("2031-03-10 02:30", losAngeles), at("2031-03-11", losAngeles)])
}

@Test func untilSwitchesBetweenADateAndTheEndOfThatDayInUTC() throws {
    let toTimed = try edited(["RRULE:FREQ=WEEKLY;UNTIL=20310922;BYDAY=MO"], from: place("2031-09-01", allDay: true), to: place("2031-09-01 09:00"))
    #expect(toTimed.lines == ["RRULE:FREQ=WEEKLY;UNTIL=20310923T065959Z;BYDAY=MO"])
    let toDay = try edited(["RRULE:FREQ=WEEKLY;UNTIL=20310923T065959Z;BYDAY=MO"], from: place("2031-09-01 09:00"), to: place("2031-09-01", allDay: true))
    #expect(toDay.lines == ["RRULE:FREQ=WEEKLY;UNTIL=20310922;BYDAY=MO"])
    let counted = try edited(["RRULE:FREQ=DAILY;COUNT=3"], from: place("2031-09-01 09:00"), to: place("2031-09-01", allDay: true))
    #expect(counted.lines == ["RRULE:FREQ=DAILY;COUNT=3"])
}

@Test(arguments: [
    ("RRULE:FREQ=WEEKLY;BYDAY=TU,TH", "2031-01-06", "2031-01-07"),
    ("RRULE:FREQ=WEEKLY;BYDAY=TU,TH", "2031-01-09", "2031-01-09"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", "2031-01-11", "2031-01-13"),
    ("RRULE:FREQ=MONTHLY;BYDAY=1MO", "2031-01-07", "2031-02-03"),
    ("RRULE:FREQ=MONTHLY;BYDAY=3WE", "2031-01-06", "2031-01-15"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2031-01-06", "2031-01-31"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-2FR", "2031-01-06", "2031-01-24"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=31", "2031-02-01", "2031-03-31"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=15", "2031-01-06", "2031-01-15"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=-1", "2031-01-06", "2031-01-31"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=-2", "2031-02-01", "2031-02-27"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "2031-01-02", "2031-01-15"),
    ("RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15", "2031-01-06", "2031-03-15"),
    ("RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29", "2031-01-06", "2032-02-29"),
    ("RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH", "2031-01-06", "2031-11-27"),
    ("RRULE:FREQ=DAILY", "2031-01-07", "2031-01-07"),
    ("RRULE:FREQ=DAILY;INTERVAL=3", "2031-01-07", "2031-01-07"),
])
func aGivenRuleMovesTheStartToTheFirstDateItHits(rule: String, start: String, first: String) throws {
    let old = place(start)
    #expect(try edited(["RRULE:FREQ=DAILY"], from: old) { $0.recurrence = [rule] }.start == at(first, losAngeles))
}

@Test(arguments: [
    ("RRULE:FREQ=YEARLY", "2031-01-05"),
    ("RRULE:FREQ=YEARLY;BYMONTH=3", "2031-03-05"),
    ("RRULE:FREQ=DAILY", "2031-01-01"),
])
func aRuleWithoutDaysHitsTheDateOfTheAnchor(rule: String, first: String) throws {
    let anchor = at("2031-01-05 09:00", losAngeles)
    let result = try edited(["RRULE:FREQ=DAILY"], from: place("2031-01-01 09:00")) { $0.recurrence = [rule]; $0.anchor = anchor }
    #expect(result.start == at(first + " 09:00", losAngeles))
}

@Test func theStartOfAnUnchangedRuleStaysWhereItIs() throws {
    let old = place("2031-01-08 09:00")
    #expect(try edited(["RRULE:FREQ=WEEKLY"], from: old).start == old.start)
    #expect(try edited(["RRULE:FREQ=MONTHLY;BYMONTHDAY=8"], from: old) { $0.count = 2 }.start == old.start)
}

@Test func aRuleThePlacementCannotFollowFailsOnlyWhenTheStartMustMove() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU,WE,TH,FR;COUNT=3"]
    #expect(throws: HTTPError.self) { try edited(rule, from: place("2031-01-31 09:00"), to: place("2031-02-01 09:00")) }
    #expect(throws: HTTPError.self) { try edited(["RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15"], from: place("2031-03-15 09:00"), to: place("2031-03-16 09:00")) }
    #expect(try edited(rule, from: place("2031-01-31 09:00")) { $0.count = 5 }.lines == ["RRULE:FREQ=MONTHLY;COUNT=5;BYSETPOS=-1;BYDAY=MO,TU,WE,TH,FR"])
    #expect(try edited(rule, from: place("2031-01-31 09:00"), to: place("2031-01-31 11:00")).lines == rule)
}

@Test func countOfReadsTheCountOfTheRule() {
    #expect(countOf(["RRULE:FREQ=DAILY;COUNT=7", "EXDATE:20310310T093000Z"]) == 7)
    #expect(countOf(["RRULE:FREQ=DAILY;UNTIL=20310310"]) == nil)
}

@Test(arguments: [
    (RepeatPreset.daily, "RRULE:FREQ=DAILY"),
    (.weekdays, "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
    (.weekly, "RRULE:FREQ=WEEKLY;BYDAY=MO"),
    (.monthly, "RRULE:FREQ=MONTHLY;BYMONTHDAY=14"),
    (.monthlyWeekday, "RRULE:FREQ=MONTHLY;BYDAY=2MO"),
    (.monthlyLastWeekday, "RRULE:FREQ=MONTHLY;BYDAY=-1MO"),
    (.yearly, "RRULE:FREQ=YEARLY"),
])
func repeatBuildsGoogleStyleRules(rule: RepeatPreset, expected: String) {
    #expect(rule.rule(starting: at("2026-12-14 09:00", losAngeles), in: losAngeles) == expected)
}

@Test func repeatNamesTheLastWeekdayWhenTheDateIsInTheFifthWeek() {
    #expect(RepeatPreset.monthlyWeekday.rule(starting: at("2026-12-31 09:00", losAngeles), in: losAngeles) == "RRULE:FREQ=MONTHLY;BYDAY=-1TH")
}

@Test func draggingANthWeekdayOccurrenceTakesTheWeekOfTheDropDay() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=3"]
    let result = try edited(rule, from: place("2031-01-14 09:00"), to: place("2031-01-15 09:00")) {
        $0.anchor = at("2031-02-12 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=2WE;COUNT=3"])
    #expect(result.start == at("2031-01-08 09:00", losAngeles))
}

@Test func aDeletedNthWeekdayDateFollowsTheNewWeekdayInItsMonth() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYDAY=1TU", "EXDATE:20310401T160000Z"]
    let result = try edited(rule, from: place("2031-01-07 09:00"), to: place("2031-01-04 09:00")) {
        $0.anchor = at("2031-02-01 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=1SA", "EXDATE:20310405T160000Z"])
    #expect(result.start == at("2031-01-04 09:00", losAngeles))
}

@Test func aLongDragInsideOneMonthKeepsTheFirstMonthOfTheSeries() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=3"]
    let result = try edited(rule, from: place("2031-01-14 09:00"), to: place("2031-02-03 09:00")) {
        $0.anchor = at("2031-03-31 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=-1MO;COUNT=3"])
    #expect(result.start == at("2031-01-27 09:00", losAngeles))
}

@Test func aFifthWeekdayRuleStaysTheFifth() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYDAY=5FR"]
    let result = try edited(rule, from: place("2031-01-31 09:00"), to: place("2031-01-30 09:00")) {
        $0.anchor = at("2031-05-29 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=5TH"])
    #expect(result.start == at("2031-01-30 09:00", losAngeles))
}

@Test func aDeletedDayOfMonthDateFollowsTheNewDayAcrossAMonthEnd() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYMONTHDAY=30;COUNT=5", "EXDATE:20310430T160000Z"]
    let result = try edited(rule, from: place("2031-01-30 09:00"), to: place("2031-02-02 09:00")) {
        $0.anchor = at("2031-04-02 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYMONTHDAY=2;COUNT=5", "EXDATE:20310502T160000Z"])
    #expect(result.start == at("2031-02-02 09:00", losAngeles))
}
