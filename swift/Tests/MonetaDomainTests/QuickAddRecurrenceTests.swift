import Foundation
import MonetaDomain
import Testing

struct QuickAddRecurrenceTests {
    let seriesStart = try? timedTime("2026-12-11 13:00", in: QuickAddFixture.zone)

    @Test(arguments: [
        ("standup every day 9am", "RRULE:FREQ=DAILY"),
        ("standup daily 9am", "RRULE:FREQ=DAILY"),
        ("pay every weekday 9am", "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"),
        ("gym every mon and wed 6pm", "RRULE:FREQ=WEEKLY;BYDAY=MO,WE"),
        ("gym every wed, mon & fri 6pm", "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR"),
        ("sync every 2 weeks fri 10am", "RRULE:FREQ=WEEKLY;INTERVAL=2"),
        ("retro every other week tue 2pm", "RRULE:FREQ=WEEKLY;INTERVAL=2"),
        ("review weekly fri 3pm", "RRULE:FREQ=WEEKLY"),
        ("rent monthly 5th 9am", "RRULE:FREQ=MONTHLY"),
        ("every month 1st 9am invoice", "RRULE:FREQ=MONTHLY"),
        ("birthday yearly dec 20 noon", "RRULE:FREQ=YEARLY"),
    ])
    func `recurrence words become an RFC 5545 rule`(text: String, line: String) throws {
        let start = try #require(seriesStart)
        let recurrence = try #require(QuickAddFixture.parse(text).recurrence)
        #expect(RFC5545.format(recurrence, start: start) == [line])
        #expect(try RFC5545.parse([line], start: start) == recurrence)
    }

    @Test func `a weekly rule without a day starts on the next matching weekday`() {
        let add = QuickAddFixture.parse("gym every mon 6pm")
        #expect(QuickAddFixture.describe(add) == "event 2026-12-14 18:00-19:00")
        #expect(add.title == "gym")
    }

    @Test func `a repeating phrase with no time makes a repeating todo`() throws {
        guard case .todo(.create(let draft))? = QuickAddFixture.parse("#todo water plants every 3 days").command else {
            throw QuickAddCommandTests.CommandMismatch.notATodoCreate
        }
        let line = "RRULE:FREQ=DAILY;INTERVAL=3"
        let start = try #require(seriesStart)
        let expected = try RFC5545.parse([line], start: start)
        #expect(draft.title == "water plants")
        #expect(draft.repeat == expected.rule.map(TodoRepeat.schedule))
    }

    @Test func `a repeating event carries its recurrence in the draft`() throws {
        guard case .event(.create(let draft))? = QuickAddFixture.parse("standup every weekday 9am").command else {
            throw QuickAddCommandTests.CommandMismatch.notAnEventCreate
        }
        #expect(draft.recurrence != nil)
    }
}

struct WhenTests {
    let zone = QuickAddFixture.zone
    let now = QuickAddFixture.wednesdayMorning

    func parse(_ text: String) -> When? { When.parse(text, now: now, zone: zone) }

    func described(_ text: String) -> String? {
        switch parse(text) {
        case .day(let day)?: "day \(day)"
        case .instant(let instant)?: "at \(localText(instant, in: zone))"
        case nil: nil
        }
    }

    @Test(arguments: [
        ("fri 1pm", "at 2026-12-11 13:00"),
        ("tomorrow", "day 2026-12-10"),
        ("tomorrow 2pm", "at 2026-12-10 14:00"),
        ("next mon", "day 2026-12-14"),
        ("dec 11 noon", "at 2026-12-11 12:00"),
        ("2026-12-10", "day 2026-12-10"),
        ("2026-12-10T09:00", "at 2026-12-10 09:00"),
        ("2026-12-10T09:00:00-05:00", "at 2026-12-10 09:00"),
        ("2026-12-10T09:00Z", "at 2026-12-10 04:00"),
        ("2026-12-10T14:30+01:00", "at 2026-12-10 08:30"),
        ("in 2 hours", "at 2026-12-09 12:00"),
        ("in 2 weeks", "day 2026-12-23"),
    ])
    func `a when parses to a day or an instant`(text: String, expected: String) {
        #expect(described(text) == expected)
    }

    @Test(arguments: ["", "banana", "lunch fri", "fri 1pm-2pm", "45m", "all day", "dec 11-13", "fri 1pm for 1h", "2026-02-30"])
    func `text that is not one point in time is rejected`(text: String) {
        #expect(parse(text) == nil)
    }

    @Test func `a day becomes a due day and an instant a due time`() throws {
        let day = try #require(parse("tomorrow"))
        #expect(day.due == .day(CivilDate("2026-12-10")!))
        let instant = try #require(parse("tomorrow 2pm"))
        #expect(instant.due == .at(localDate("2026-12-10 14:00", in: zone)))
    }

    @Test func `a when becomes an all-day or a timed event time`() throws {
        let day = try #require(parse("tomorrow"))
        #expect(day.eventTime(length: .seconds(3600), zone: zone) == .allDay(DayRange(day: CivilDate("2026-12-10")!)))
        let instant = try #require(parse("tomorrow 2pm"))
        guard case .timed(let range) = instant.eventTime(length: .seconds(2700), zone: zone) else { throw QuickAddCommandTests.CommandMismatch.notAnEventCreate }
        #expect(range.end.timeIntervalSince(range.start) == 2700)
        #expect(range.startZone == zone)
    }
}
