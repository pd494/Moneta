import Foundation
import MonetaDomain
import Testing

struct RFC5545Tests {
    let timedStart: EventTime
    let allDayStart: EventTime

    init() throws {
        timedStart = try timedTime("2026-03-02 09:00", in: Zones.newYork)
        allDayStart = try allDayTime("2026-03-02")
    }

    @Test(arguments: [
        "RRULE:FREQ=DAILY",
        "RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=10",
        "RRULE:FREQ=WEEKLY;COUNT=5;BYDAY=TU,FR",
        "RRULE:FREQ=MONTHLY;BYDAY=2TU",
        "RRULE:FREQ=MONTHLY;BYDAY=-1FR",
        "RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15,-1",
        "RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1",
        "RRULE:FREQ=YEARLY;BYYEARDAY=1,100,-1",
        "RRULE:FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO",
        "RRULE:FREQ=DAILY;BYHOUR=9,17;BYMINUTE=0,30",
        "RRULE:FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1",
        "RRULE:FREQ=WEEKLY;BYDAY=SU;WKST=SU",
        "RRULE:FREQ=DAILY;UNTIL=20261231T235959Z",
        "EXDATE;TZID=America/New_York:20260309T090000,20260316T090000",
        "RDATE;TZID=America/New_York:20260310T090000",
    ])
    func `a timed series line prints back as it was read`(line: String) throws {
        let isRule = line.hasPrefix("RRULE")
        let lines = isRule ? [line] : ["RRULE:FREQ=DAILY", line]
        let recurrence = try RFC5545.parse(lines, start: timedStart)
        #expect(RFC5545.format(recurrence, start: timedStart) == lines)
    }

    @Test(arguments: [
        ["RRULE:FREQ=DAILY;UNTIL=20261231"],
        ["RRULE:FREQ=WEEKLY;BYDAY=MO,WE", "RDATE;VALUE=DATE:20260310", "EXDATE;VALUE=DATE:20260309,20260316"],
    ])
    func `an all-day series line prints back as it was read`(lines: [String]) throws {
        let recurrence = try RFC5545.parse(lines, start: allDayStart)
        #expect(RFC5545.format(recurrence, start: allDayStart) == lines)
    }

    @Test func `a reordered rule with default parts parses to the same recurrence as its canonical form`() throws {
        let messy = try RFC5545.parse(["rrule:BYDAY=TU,FR;wkst=mo;COUNT=5;INTERVAL=1;FREQ=weekly"], start: timedStart)
        let canonical = try RFC5545.parse(["RRULE:FREQ=WEEKLY;COUNT=5;BYDAY=TU,FR"], start: timedStart)
        #expect(messy == canonical)
        #expect(RFC5545.format(messy, start: timedStart) == ["RRULE:FREQ=WEEKLY;COUNT=5;BYDAY=TU,FR"])
    }

    @Test func `a date-only until on a timed series covers the whole local day`() throws {
        let recurrence = try RFC5545.parse(["RRULE:FREQ=DAILY;UNTIL=20260305"], start: timedStart)
        let series = RecurringSeries(id: .generate(), first: timedStart, recurrence: recurrence, zone: Zones.newYork)
        let occurrences = RecurrenceExpander.occurrences(of: series, in: window("2026-03-01 00:00", "2026-03-10 00:00", in: Zones.newYork))
        #expect(startTexts(occurrences, in: Zones.newYork).last == "2026-03-05 09:00")
    }

    @Test func `a UTC exdate and a zoned exdate for the same moment are the same exclusion`() throws {
        let utcForm = try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE:20260309T130000Z"], start: timedStart)
        let zonedForm = try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE;TZID=America/New_York:20260309T090000"], start: timedStart)
        #expect(utcForm == zonedForm)
    }

    @Test func `an exdate without a zone reads in the series zone`() throws {
        let floating = try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE:20260309T090000"], start: timedStart)
        let zoned = try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE;TZID=America/New_York:20260309T090000"], start: timedStart)
        #expect(floating == zoned)
    }

    @Test func `count together with until is rejected`() {
        #expect(throws: DomainError.recurrenceHasCountAndUntil) {
            try RFC5545.parse(["RRULE:FREQ=DAILY;COUNT=3;UNTIL=20261231T000000Z"], start: timedStart)
        }
    }

    @Test(arguments: [
        ("RRULE:FREQ=DAILY;BYSECOND=5", DomainError.unsupportedRecurrencePart("BYSECOND")),
        ("RRULE:FREQ=DAILY;X-CUSTOM=1", DomainError.unsupportedRecurrencePart("X-CUSTOM")),
        ("EXRULE:FREQ=DAILY", DomainError.unsupportedRecurrencePart("EXRULE")),
        ("DTSTART:20260302T090000Z", DomainError.unsupportedRecurrencePart("DTSTART")),
    ])
    func `an unknown part is rejected by name`(line: String, error: DomainError) {
        #expect(throws: error) { try RFC5545.parse([line], start: timedStart) }
    }

    @Test(arguments: [
        ("RRULE:FREQ=FORTNIGHTLY", "FREQ"),
        ("RRULE:FREQ=DAILY;INTERVAL=0", "INTERVAL"),
        ("RRULE:FREQ=DAILY;COUNT=abc", "COUNT"),
        ("RRULE:FREQ=WEEKLY;BYDAY=XX", "BYDAY"),
        ("RRULE:FREQ=MONTHLY;BYDAY=0MO", "BYDAY"),
        ("RRULE:FREQ=MONTHLY;BYMONTHDAY=0", "BYMONTHDAY"),
        ("RRULE:FREQ=MONTHLY;BYMONTHDAY=32", "BYMONTHDAY"),
        ("RRULE:FREQ=YEARLY;BYMONTH=13", "BYMONTH"),
        ("RRULE:FREQ=DAILY;BYHOUR=24", "BYHOUR"),
        ("RRULE:FREQ=DAILY;BYMINUTE=60", "BYMINUTE"),
        ("RRULE:FREQ=WEEKLY;WKST=XX", "WKST"),
        ("RRULE:FREQ=DAILY;UNTIL=tomorrow", "UNTIL"),
        ("RRULE:FREQ=DAILY;UNTIL=20260230", "UNTIL"),
    ])
    func `a bad value is rejected with its part`(line: String, part: String) {
        let error = #expect(throws: DomainError.self) { try RFC5545.parse([line], start: timedStart) }
        guard case .invalidRecurrenceValue(let reported, _) = error else {
            Issue.record("unexpected error \(String(describing: error))")
            return
        }
        #expect(reported == part)
    }

    @Test(arguments: [
        "FREQ=DAILY",
        "RRULE:",
        "RRULE:FREQ",
        "RRULE:INTERVAL=2",
        "RRULE:FREQ=DAILY;FREQ=WEEKLY",
        "RRULE;X=1:FREQ=DAILY",
    ])
    func `a malformed line is rejected`(line: String) {
        let error = #expect(throws: DomainError.self) { try RFC5545.parse([line], start: timedStart) }
        guard case .malformedRecurrence = error else {
            Issue.record("unexpected error \(String(describing: error))")
            return
        }
    }

    @Test func `a second rule line is rejected`() {
        #expect(throws: DomainError.unsupportedRecurrencePart("multiple RRULE lines")) {
            try RFC5545.parse(["RRULE:FREQ=DAILY", "RRULE:FREQ=WEEKLY"], start: timedStart)
        }
    }

    @Test func `exdate values must match the series kind`() {
        #expect(throws: DomainError.self) {
            try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE;VALUE=DATE:20260309"], start: timedStart)
        }
        #expect(throws: DomainError.self) {
            try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE:20260309T090000Z"], start: allDayStart)
        }
        #expect(throws: DomainError.self) {
            try RFC5545.parse(["RRULE:FREQ=DAILY", "EXDATE;TZID=Mars/Olympus:20260309T090000"], start: timedStart)
        }
    }

    @Test func `exclusions alone are not a recurrence`() {
        #expect(throws: DomainError.recurrenceWithoutDates) {
            try RFC5545.parse(["EXDATE;VALUE=DATE:20260309"], start: allDayStart)
        }
    }
}
