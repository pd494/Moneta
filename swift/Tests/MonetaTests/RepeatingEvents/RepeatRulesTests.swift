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
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2026-12-25", "2026-12-24", "RRULE:FREQ=MONTHLY;BYDAY=-2TH"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2027-01-29", "2027-01-28", "RRULE:FREQ=MONTHLY;BYDAY=-1TH"),
    ("RRULE:FREQ=MONTHLY;BYDAY=4TH", "2027-01-28", "2027-01-29", "RRULE:FREQ=MONTHLY;BYDAY=5FR"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR", "2026-12-14", "2026-12-15", "RRULE:FREQ=WEEKLY;BYDAY=TU,TH,SA"),
    ("RRULE:FREQ=WEEKLY;BYDAY=SU", "2026-12-13", "2026-12-14", "RRULE:FREQ=WEEKLY;BYDAY=MO"),
    ("RRULE:FREQ=WEEKLY;BYDAY=MO", "2026-12-14", "2026-12-13", "RRULE:FREQ=WEEKLY;BYDAY=SU"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=15", "2026-12-15", "2026-12-17", "RRULE:FREQ=MONTHLY;BYMONTHDAY=17"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=31", "2026-12-31", "2027-01-01", "RRULE:FREQ=MONTHLY;BYMONTHDAY=1"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "2026-12-15", "2026-12-17", "RRULE:FREQ=MONTHLY;BYMONTHDAY=3,17"),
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
    ("RRULE:FREQ=MONTHLY;BYDAY=1MO", "2031-01-07", "2031-02-03"),
    ("RRULE:FREQ=MONTHLY;BYDAY=-1FR", "2031-01-06", "2031-01-31"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=31", "2031-02-01", "2031-03-31"),
    ("RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15", "2031-01-02", "2031-01-15"),
    ("RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=15", "2031-01-06", "2031-03-15"),
    ("RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH", "2031-01-06", "2031-11-27"),
    ("RRULE:FREQ=DAILY;INTERVAL=3", "2031-01-07", "2031-01-07"),
])
func aGivenRuleMovesStartToFirstMatchOnAnExistingSeries(rule: String, start: String, expected: String) throws {
    #expect(try edited(["RRULE:FREQ=DAILY"], from: place(start)) { $0.recurrence = [rule] }.start == at(expected, losAngeles))
    #expect(try edited([], from: place(start)) { $0.recurrence = [rule] }.start == at(start, losAngeles))
}

@Test(arguments: [RepeatPreset.daily, .weekly, .monthly, .monthlyWeekday, .yearly], ["2031-01-04", "2031-01-31"])
func aPresetStartsOnTheEventsOwnDay(preset: RepeatPreset, start: String) throws {
    let rule = preset.rule(starting: at(start, losAngeles), in: losAngeles)
    #expect(try edited(["RRULE:FREQ=DAILY"], from: place(start)) { $0.recurrence = [rule] }.start == at(start, losAngeles))
}

@Test(arguments: [("2031-01-11", "2031-01-13"), ("2031-01-12", "2031-01-13"), ("2031-01-13", "2031-01-13")])
func aWeekdaysRuleMovesWeekendStartsToMonday(start: String, expected: String) throws {
    let weekdays = RepeatPreset.weekdays.rule(starting: at(start, losAngeles), in: losAngeles)
    let result = try edited(["RRULE:FREQ=DAILY"], from: place(start)) { $0.recurrence = [weekdays] }
    #expect(result.start == at(expected, losAngeles))
    #expect(result.lines == [weekdays])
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

@Test func draggingToAFifthMondaySkipsMonthsWithoutOne() throws {
    let rule = ["RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=3"]
    let result = try edited(rule, from: place("2031-01-14 09:00"), to: place("2031-02-03 09:00")) {
        $0.anchor = at("2031-03-31 09:00", losAngeles)
    }
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=5MO;COUNT=3"])
    #expect(result.start == at("2031-03-31 09:00", losAngeles))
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

@Test(arguments: [
    ("2044-09-02 22:00", "2044-09-03 22:00", losAngeles, 1),
    ("2044-09-02 22:00", "2044-09-03 22:00", kolkata, 1),
    ("2044-09-02 22:00", "2044-09-02 23:30", losAngeles, 0),
    ("2044-11-05 12:00", "2044-11-06 12:00", losAngeles, 1),
    ("2044-03-12 00:30", "2044-03-14 23:30", losAngeles, 2),
])
func dayOffsetsCountCalendarDaysInTheGivenZone(from: String, to: String, zone: TimeZone, expected: Int) {
    #expect(Calendar.gregorian(zone).days(from: at(from, zone), to: at(to, zone)) == expected)
}

@Test func theSameTwoInstantsCanBeOneDayApartInOneZoneAndNoneInAnother() {
    let slot = at("2044-09-02 22:00", losAngeles)
    let later = at("2044-09-03 02:00", losAngeles)
    #expect(Calendar.gregorian(losAngeles).days(from: slot, to: later) == 1)
    #expect(Calendar.gregorian(kolkata).days(from: slot, to: later) == 0)
}

@Test func shiftingToAnotherZoneAcrossDSTKeepsTheTargetWallClock() {
    let seriesStart = at("2048-03-06 09:00", newYork)
    let slot = at("2048-03-11 09:00", newYork)
    let moved = shifted(seriesStart, from: slot, in: newYork, to: at("2048-03-11 09:00", london), in: london)
    #expect(moved == at("2048-03-06 09:00", london))
}

@Test func overridesCapturesAllDivergentFieldsAndClearsRemovedOnes() {
    let master: [String: JSON] = [
        "summary": .string("Standup"),
        "description": .string("Daily note"),
        "colorId": .string("1"),
        "visibility": .string("private"),
        "transparency": .string("transparent"),
        "reminders": ["useDefault": .bool(false), "overrides": .array([["method": .string("popup"), "minutes": .number(10)]])],
        "attendees": .array([["email": .string("a@example.com")]]),
        "attachments": .array([["fileUrl": .string("https://drive.google.com/file/d/1/view")]]),
    ]
    let item: [String: JSON] = [
        "summary": .string("Standup"),
        "colorId": .string("5"),
        "reminders": ["useDefault": .bool(true)],
        "attendees": .array([["email": .string("a@example.com")], ["email": .string("b@example.com")]]),
        "guestsCanModify": .bool(true),
    ]
    let diff = overrides(of: item, from: master)
    #expect(diff["summary"] == nil)
    #expect(diff["description"] == .null)
    #expect(diff["colorId"] == .string("5"))
    #expect(diff["visibility"] == .string("default"))
    #expect(diff["transparency"] == .string("opaque"))
    #expect(diff["reminders"] == ["useDefault": .bool(true), "overrides": .null])
    #expect(diff["attendees"] == .array([["email": .string("a@example.com")], ["email": .string("b@example.com")]]))
    #expect(diff["attachments"] == .array([]))
    #expect(diff["guestsCanModify"] == .bool(true))
}

@Test func overridesCopiesGuestMembershipWithoutResponseStatus() {
    let master: [String: JSON] = [
        "attendees": .array([
            ["email": .string("a@example.com"), "displayName": .string("A"), "responseStatus": .string("needsAction")],
        ]),
    ]
    let added: [String: JSON] = [
        "attendees": .array([
            ["email": .string("a@example.com"), "displayName": .string("A"), "responseStatus": .string("accepted")],
            ["email": .string("b@example.com"), "optional": .bool(true), "responseStatus": .string("tentative"), "comment": .string("maybe")],
        ]),
    ]
    let diff = overrides(of: added, from: master)
    #expect(
        diff["attendees"] == .array([
            ["email": .string("a@example.com"), "displayName": .string("A")],
            ["email": .string("b@example.com"), "optional": .bool(true)],
        ]))

    let rsvpOnly: [String: JSON] = [
        "attendees": .array([
            ["email": .string("a@example.com"), "displayName": .string("A"), "responseStatus": .string("accepted")],
        ]),
    ]
    #expect(overrides(of: rsvpOnly, from: master)["attendees"] == nil)
}

@Test func clonedMasterStripsGuestResponseStatus() {
    let raw: [String: JSON] = [
        "id": .string("orig"),
        "iCalUID": .string("uid@google.com"),
        "summary": .string("Standup"),
        "attendees": .array([
            ["email": .string("a@example.com"), "displayName": .string("A"), "responseStatus": .string("accepted"), "comment": .string("in")],
            ["email": .string("b@example.com"), "optional": .bool(true), "responseStatus": .string("declined")],
        ]),
    ]
    let cloned = clonedMaster(raw, start: ["date": .string("2056-05-05")], end: ["date": .string("2056-05-06")], recurrence: .array([]))
    #expect(cloned["id"] == nil)
    #expect(cloned["iCalUID"] == nil)
    #expect(
        cloned["attendees"] == .array([
            ["email": .string("a@example.com"), "displayName": .string("A")],
            ["email": .string("b@example.com"), "optional": .bool(true)],
        ]))
}

@Test func aNewRuleOnAnExistingSeriesMovesStartToFirstMatch() throws {
    let result = try edited(["RRULE:FREQ=DAILY;COUNT=5"], from: place("2056-05-01 09:00")) {
        $0.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=WE"]
        $0.anchor = at("2056-05-03 09:00", losAngeles)
    }
    #expect(result.start == at("2056-05-03 09:00", losAngeles))
}

@Test func onRuleRejectsStaleExdatesAndOffRuleStarts() {
    let daily = place("2056-08-02 09:00")
    #expect(onRule("RRULE:FREQ=DAILY;COUNT=6", at("2056-08-06 09:00", losAngeles), from: daily))
    #expect(!onRule("RRULE:FREQ=DAILY;COUNT=6", at("2056-08-06 10:00", losAngeles), from: daily))

    let weekly = place("2052-09-03 09:00")
    #expect(!onRule("RRULE:FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4", at("2052-09-03 09:00", losAngeles), from: weekly))
    #expect(onRule("RRULE:FREQ=WEEKLY;BYDAY=MO,FR;COUNT=4", at("2052-09-06 09:00", losAngeles), from: weekly))

    let setPos = place("2054-08-11 09:00")
    let setPosRule = "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=4"
    #expect(!onRule(setPosRule, at("2054-08-11 09:00", losAngeles), from: setPos))
    #expect(onRule(setPosRule, at("2054-08-31 09:00", losAngeles), from: setPos))

    let everyTwo = place("2056-08-01 09:00")
    #expect(onRule("RRULE:FREQ=DAILY;INTERVAL=2;COUNT=5", at("2056-08-03 09:00", losAngeles), from: everyTwo))
    #expect(!onRule("RRULE:FREQ=DAILY;INTERVAL=2;COUNT=5", at("2056-08-02 09:00", losAngeles), from: everyTwo))
}

@Test func savedErrorKeepsHttpStatusAndAnnotatesNonHttpErrors() {
    let http = savedError(HTTPError(503, "down", reason: "backendError", provider: "Google"), "The edit is saved.") as? HTTPError
    #expect(http?.status == 503)
    #expect(http?.reason == "backendError")
    #expect(http?.provider == "Google")
    #expect(http?.message == "down\nThe edit is saved.")

    let url = savedError(URLError(.timedOut), "The edit is saved.")
    #expect(!(url is HTTPError))
    #expect(url.localizedDescription.contains("The edit is saved."))
}

@Test func yearlyOrdinalBydayMatchesNthWeekdayOfYearWithoutBymonth() throws {
    let start = place("2060-01-05 09:00")
    let rule = "RRULE:FREQ=YEARLY;BYDAY=20MO;COUNT=4"
    #expect(!onRule(rule, at("2060-01-05 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2060-05-17 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2061-05-16 09:00", losAngeles), from: start))
    #expect(try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = [rule] }.start == at("2060-05-17 09:00", losAngeles))

    let lastFriday = "RRULE:FREQ=YEARLY;BYDAY=-1FR;COUNT=2"
    #expect(onRule(lastFriday, at("2060-12-31 09:00", losAngeles), from: start))
    #expect(!onRule(lastFriday, at("2060-01-30 09:00", losAngeles), from: start))
}

@Test func yearlyByyeardayMatchesPositiveAndNegativeDaysAndMovesStart() throws {
    let start = place("2060-01-05 09:00")
    let rule = "RRULE:FREQ=YEARLY;BYYEARDAY=100,200;COUNT=4"
    #expect(!onRule(rule, at("2060-01-05 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2060-04-09 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2060-07-18 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2061-04-10 09:00", losAngeles), from: start))

    let moved = try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = ["RRULE:FREQ=YEARLY;BYYEARDAY=100;COUNT=3"] }
    #expect(moved.start == at("2060-04-09 09:00", losAngeles))

    let neg = try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = ["RRULE:FREQ=YEARLY;BYYEARDAY=-1;COUNT=2"] }
    #expect(neg.start == at("2060-12-31 09:00", losAngeles))
}

@Test func yearlyByweeknoWithWkstMovesStartAndMatches() throws {
    let start = place("2060-01-05 09:00")
    let rule = "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=FR;COUNT=3"
    let moved = try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = [rule] }
    #expect(moved.start == at("2060-05-14 09:00", losAngeles))
    #expect(!onRule(rule, at("2060-01-09 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2060-05-14 09:00", losAngeles), from: start))

    let sundayStart = "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=FR;WKST=SU;COUNT=3"
    #expect(try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = [sundayStart] }.start == at("2060-05-21 09:00", losAngeles))
}

@Test func yearlyBysetposFindsLastWeekdayOfYearAndIsBounded() throws {
    let start = place("2061-01-05 09:00")
    let rule = "RRULE:FREQ=YEARLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=2"
    let moved = try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = [rule] }
    #expect(moved.start == at("2061-12-30 09:00", losAngeles))
    #expect(onRule(rule, at("2061-12-30 09:00", losAngeles), from: start))
    #expect(!onRule(rule, at("2061-01-31 09:00", losAngeles), from: start))
}

@Test func earlierInstancesKeysByOriginalStartTimeIncludingMovedPastSlot() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    func item(_ id: String, start: String, original: String, status: String = "confirmed") throws -> Event {
        let json = """
        {"id":"\(id)","status":"\(status)","start":{"dateTime":"\(start)"},"end":{"dateTime":"\(start)"},"originalStartTime":{"dateTime":"\(original)"}}
        """
        return try decoder.decode(Event.self, from: Data(json.utf8))
    }
    let normal = try item("s_1", start: "2061-01-05T17:00:00Z", original: "2061-01-05T17:00:00Z")
    let movedPast = try item("s_2", start: "2061-01-20T17:00:00Z", original: "2061-01-06T17:00:00Z")
    let movedBefore = try item("s_4", start: "2061-01-07T17:00:00Z", original: "2061-01-15T17:00:00Z")
    let cancelled = try item("s_3", start: "2061-01-07T17:00:00Z", original: "2061-01-07T17:00:00Z", status: "cancelled")
    let slot = at("2061-01-10 09:00", losAngeles)
    let result = earlierInstances(before: slot, from: [normal, movedBefore], exceptions: [normal, movedPast, movedBefore, cancelled], in: losAngeles)
    #expect(result.map(\.id) == ["s_1", "s_2"])
}

@Test func byweeknoMatchesGoogleYearClampingAndWeek53() throws {
    let start = place("2062-01-05 09:00")
    let rule = "RRULE:FREQ=YEARLY;BYWEEKNO=53;BYDAY=MO,SU;COUNT=4"
    #expect(onRule(rule, at("2063-12-31 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2064-12-29 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2065-12-28 09:00", losAngeles), from: start))
    #expect(!onRule(rule, at("2066-01-03 09:00", losAngeles), from: start))
    #expect(onRule(rule, at("2068-12-31 09:00", losAngeles), from: start))

    let week53NoDay = try edited(["RRULE:FREQ=DAILY"], from: start) { $0.recurrence = ["RRULE:FREQ=YEARLY;BYWEEKNO=53;COUNT=2"] }
    #expect(week53NoDay.start == at("2063-12-31 09:00", losAngeles))

    let start2063 = place("2063-01-05 09:00")
    #expect(!onRule("RRULE:FREQ=YEARLY;BYMONTH=12;BYWEEKNO=1;BYDAY=MO,TU,WE", at("2063-12-31 09:00", losAngeles), from: start2063))
    #expect(!onRule("RRULE:FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO,TU", at("2063-12-31 09:00", losAngeles), from: start2063))
    #expect(onRule("RRULE:FREQ=YEARLY;BYWEEKNO=1;BYDAY=MO,TU", at("2064-01-01 09:00", losAngeles), from: start2063))
    #expect(onRule("RRULE:FREQ=YEARLY;BYWEEKNO=-1;BYDAY=MO", at("2063-12-24 09:00", losAngeles), from: start2063))
    #expect(!onRule("RRULE:FREQ=YEARLY;BYWEEKNO=-1;BYDAY=MO", at("2063-12-31 09:00", losAngeles), from: start2063))
    #expect(onRule("RRULE:FREQ=YEARLY;BYWEEKNO=-1;BYDAY=MO", at("2065-12-28 09:00", losAngeles), from: start2063))
    #expect(onRule("RRULE:FREQ=YEARLY;BYWEEKNO=-53;BYDAY=FR", at("2066-01-01 09:00", losAngeles), from: start2063))
}

@Test func editRulesRejectsARuleWithNoMatchingDates() {
    #expect(throws: HTTPError.self) {
        try edited(["RRULE:FREQ=DAILY"], from: place("2063-01-05 09:00")) {
            $0.recurrence = ["RRULE:FREQ=YEARLY;BYMONTH=12;BYWEEKNO=1;BYDAY=MO,TU,WE"]
        }
    }
    #expect(throws: HTTPError.self) {
        try edited(["RRULE:FREQ=DAILY"], from: place("2063-01-05 09:00")) {
            $0.recurrence = ["RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30"]
        }
    }
}

@Test func firstMatchFindsLeapDayAcrossCenturyNonLeapYear() throws {
    for freq in ["YEARLY", "MONTHLY", "DAILY"] {
        let result = try edited(["RRULE:FREQ=DAILY"], from: place("2096-03-01 09:00")) {
            $0.recurrence = ["RRULE:FREQ=\(freq);BYMONTH=2;BYMONTHDAY=29"]
        }
        #expect(result.start == at("2104-02-29 09:00", losAngeles))
    }
    let weeklyLeap = try edited(["RRULE:FREQ=DAILY"], from: place("2096-03-01 09:00")) {
        $0.recurrence = ["RRULE:FREQ=WEEKLY;BYMONTH=2;BYMONTHDAY=29"]
    }
    #expect(weeklyLeap.start == at("2120-02-29 09:00", losAngeles))
    let leapMonday = try edited(["RRULE:FREQ=DAILY"], from: place("2096-03-01 09:00")) {
        $0.recurrence = ["RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=29;BYDAY=MO"]
    }
    #expect(leapMonday.start == at("2112-02-29 09:00", losAngeles))
}

@Test func dateLinesParsesPeriodStartsAndSkipsMalformedValues() {
    let lines = [
        "RDATE;VALUE=PERIOD:20630105T170000Z/20630105T180000Z,20630106T170000Z/PT1H",
        "RDATE;TZID=Not/A_Zone:20630107T090000",
        "RDATE:not-a-date",
        "RDATE",
    ]
    #expect(
        dateLines("RDATE", in: lines, zone: losAngeles)
            == [at("2063-01-05 09:00", losAngeles), at("2063-01-06 09:00", losAngeles), at("2063-01-07 09:00", losAngeles)])
}

@Test func boundsAndLocalClockArePartOfMembership() {
    let p = place("2067-03-11 02:30")
    let fourth = at("2067-03-14 02:30", losAngeles)
    #expect(!onRule("RRULE:FREQ=DAILY;COUNT=3", fourth, from: p))
    #expect(!onRule("RRULE:FREQ=DAILY;UNTIL=20670313T103000Z", fourth, from: p))
    #expect(throws: HTTPError.self) {
        try edited(["RRULE:FREQ=DAILY"], from: p) {
            $0.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20670312T103000Z"]
        }
    }
    #expect(shifted(p.start, from: at("2067-03-13 03:30", losAngeles), in: losAngeles,
                    to: at("2067-03-13 04:30", losAngeles), in: losAngeles) == at("2067-03-11 04:30", losAngeles))
}

@Test func rdateOnlyMovesAndPreservesExclusions() throws {
    let result = try edited(["RDATE:20670203T170000Z", "EXDATE:20670203T170000Z"], from: place("2067-02-01 09:00"), to: place("2067-02-01 10:00"))
    #expect(result.lines == ["RDATE:20670203T180000Z", "EXDATE:20670203T180000Z"])
}

@Test func offRuleRdateRemainsExcludedWhenTheRuleMoves() throws {
    let result = try edited(["RRULE:FREQ=DAILY", "RDATE:20670203T190000Z", "EXDATE:20670203T190000Z"], from: place("2067-02-01 09:00"), to: place("2067-02-01 10:00"))
    #expect(result.lines == ["RRULE:FREQ=DAILY", "RDATE:20670203T190000Z", "EXDATE:20670203T190000Z"])
}

@Test func invalidRuleInputsDoNotBecomeAnotherFrequency() {
    for rule in ["RRULE:FREQ=UNKNOWN", "RRULE:FREQ=DAILY;INTERVAL=0", "RRULE:FREQ=DAILY;COUNT=-1", "RRULE:FREQ=DAILY;COUNT=2;UNTIL=20671231T000000Z"] {
        #expect(throws: HTTPError.self) {
            try edited(["RRULE:FREQ=DAILY"], from: place("2067-02-01 09:00")) { $0.recurrence = [rule] }
        }
    }
}

@Test func movingTheStartAcrossSpringForwardKeepsTheLength() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let json = """
    {"id":"series","start":{"dateTime":"2026-03-07T09:30:00Z"},"end":{"dateTime":"2026-03-07T11:30:00Z"},"recurrence":["RRULE:FREQ=DAILY"]}
    """
    let current = try decoder.decode(Event.self, from: Data(json.utf8))
    var edit = EventEdit()
    edit.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=SU"]
    let result = try times(of: edit, current: current, userZone: losAngeles, defaultLength: 30)
    #expect(result.start["dateTime"]?.string == "2026-03-08T09:30:00Z")
    #expect(result.end["dateTime"]?.string == "2026-03-08T11:30:00Z")
}

@Test func allDayUntilUsesLastLocalOccurrence() throws {
    let rule = ["RRULE:FREQ=WEEKLY;UNTIL=20310923T020000Z;BYDAY=MO"]
    let result = try edited(rule, from: place("2031-09-01 19:00"), to: place("2031-09-01", allDay: true))
    #expect(result.lines == ["RRULE:FREQ=WEEKLY;UNTIL=20310922;BYDAY=MO"])
}

@Test func splittingOnTheSecondRulePreservesBothCounts() throws {
    let rules = ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4", "RRULE:FREQ=WEEKLY;BYDAY=WE;COUNT=5"]
    let split = try splitRules(rules, from: place("2031-01-06 09:00"), at: at("2031-01-15 09:00", losAngeles))
    #expect(split.earlier == ["RRULE:FREQ=WEEKLY;UNTIL=20310115T165959Z;BYDAY=MO", "RRULE:FREQ=WEEKLY;UNTIL=20310115T165959Z;BYDAY=WE"])
    #expect(split.following == ["RRULE:FREQ=WEEKLY;COUNT=2;BYDAY=MO", "RRULE:FREQ=WEEKLY;COUNT=4;BYDAY=WE"])
}

@Test func eachOrdinalMovesIndependently() throws {
    let result = try edited(["RRULE:FREQ=MONTHLY;BYDAY=1MO,3WE"], from: place("2031-01-06"), to: place("2031-01-07"))
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=1TU,3TH"])
}

@Test func googleNormalizesDateLinesAndRuleOrder() {
    let local = ["EXDATE;TZID=America/Los_Angeles:20660102T090000", "RRULE:UNTIL=20660104T165959Z;FREQ=DAILY"]
    let google = ["RRULE:FREQ=DAILY;UNTIL=20660104T165959Z", "EXDATE:20660102T170000Z"]
    #expect(excludedDates(local, in: .gmt) == excludedDates(google, in: .gmt))
    #expect(Set(parts(of: local[1])) == Set(parts(of: google[0])))
}

@Test func movingAWeekdayAlsoShiftsSelectorsMissingFromTheDragMonth() throws {
    let result = try edited(["RRULE:FREQ=MONTHLY;BYDAY=1MO,5TU,5WE"], from: place("2031-02-03"), to: place("2031-02-04"))
    #expect(result.lines == ["RRULE:FREQ=MONTHLY;BYDAY=1TU,5WE,1TH"])
}
