import Foundation
import MonetaDomain
import Testing

enum QuickAddFixture {
    static let zone = Zones.newYork
    static let wednesdayMorning = localDate("2026-12-09 10:00", in: zone)
    static let work = CalendarHint(id: calendarID("work"), name: "Work")
    static let personal = CalendarHint(id: calendarID("me"), name: "Personal", isDefault: true)
    static let calendars = [work, personal]

    static func calendarID(_ remote: String) -> CalendarID {
        guard let account = AccountID("acct") else { preconditionFailure("valid account id") }
        return CalendarID(account: account, remote: remote)
    }

    static func parse(_ text: String, now: Date = wednesdayMorning, in zone: TimeZone = zone, calendars: [CalendarHint] = calendars) -> QuickAdd {
        QuickAddParser.parse(text, now: now, zone: zone, calendars: calendars, defaultLength: .seconds(3600))
    }

    static func describe(_ add: QuickAdd, in zone: TimeZone = zone) -> String {
        switch add.kind {
        case .event(.timed(let range)):
            let start = localText(range.start, in: zone)
            let end = localText(range.end, in: zone)
            return "event \(start)-\(start.prefix(10) == end.prefix(10) ? String(end.suffix(5)) : end)"
        case .event(.allDay(let range)):
            return "allDay \(range.first)..\(range.endExclusive.adding(days: -1))"
        case .todo(let due, let estimate):
            var parts = ["todo"]
            switch due {
            case .day(let day)?: parts.append("due \(day)")
            case .at(let instant)?: parts.append("due \(localText(instant, in: zone))")
            case nil: break
            }
            if let estimate { parts.append("est \(Int(estimate.components.seconds / 60))m") }
            return parts.joined(separator: " ")
        }
    }
}

struct QuickAddGrammarTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let text: String
        let title: String
        let outcome: String
        var testDescription: String { text }
    }

    static let cases: [Case] = [
        Case(text: "lunch with sam fri 1pm 45m @work", title: "lunch with sam", outcome: "event 2026-12-11 13:00-13:45"),
        Case(text: "meeting friday 3pm", title: "meeting", outcome: "event 2026-12-11 15:00-16:00"),
        Case(text: "trip next friday", title: "trip", outcome: "todo due 2026-12-11"),
        Case(text: "sync next tue 10am", title: "sync", outcome: "event 2026-12-15 10:00-11:00"),
        Case(text: "dentist tomorrow 9am", title: "dentist", outcome: "event 2026-12-10 09:00-10:00"),
        Case(text: "gym today 6pm", title: "gym", outcome: "event 2026-12-09 18:00-19:00"),
        Case(text: "party tonight", title: "party", outcome: "event 2026-12-09 20:00-21:00"),
        Case(text: "movie tonight 9pm", title: "movie", outcome: "event 2026-12-09 21:00-22:00"),
        Case(text: "call mom 1pm", title: "call mom", outcome: "event 2026-12-09 13:00-14:00"),
        Case(text: "call mom 9am", title: "call mom", outcome: "event 2026-12-10 09:00-10:00"),
        Case(text: "wed 9am planning", title: "planning", outcome: "event 2026-12-16 09:00-10:00"),
        Case(text: "wed 11am planning", title: "planning", outcome: "event 2026-12-09 11:00-12:00"),
        Case(text: "brunch dec 12 11am", title: "brunch", outcome: "event 2026-12-12 11:00-12:00"),
        Case(text: "brunch 12/12 11am", title: "brunch", outcome: "event 2026-12-12 11:00-12:00"),
        Case(text: "brunch 2026-12-12 11am", title: "brunch", outcome: "event 2026-12-12 11:00-12:00"),
        Case(text: "release 2027-01-05T09:30", title: "release", outcome: "event 2027-01-05 09:30-10:30"),
        Case(text: "jan 5 dinner 7pm", title: "dinner", outcome: "event 2027-01-05 19:00-20:00"),
        Case(text: "dinner 7pm on sat", title: "dinner", outcome: "event 2026-12-12 19:00-20:00"),
        Case(text: "lunch 1-2pm", title: "lunch", outcome: "event 2026-12-09 13:00-14:00"),
        Case(text: "workshop tomorrow 9am-11:30am", title: "workshop", outcome: "event 2026-12-10 09:00-11:30"),
        Case(text: "design review from 2 to 4pm fri", title: "design review", outcome: "event 2026-12-11 14:00-16:00"),
        Case(text: "late show tue 11pm-1am", title: "late show", outcome: "event 2026-12-15 23:00-2026-12-16 01:00"),
        Case(text: "morning run 11-1pm", title: "morning run", outcome: "event 2026-12-09 11:00-13:00"),
        Case(text: "lunch noon", title: "lunch", outcome: "event 2026-12-09 12:00-13:00"),
        Case(text: "launch midnight", title: "launch", outcome: "event 2026-12-10 00:00-01:00"),
        Case(text: "13:00 standup", title: "standup", outcome: "event 2026-12-09 13:00-14:00"),
        Case(text: "coffee 1:30pm", title: "coffee", outcome: "event 2026-12-09 13:30-14:30"),
        Case(text: "yoga tomorrow 7:30am for 90m", title: "yoga", outcome: "event 2026-12-10 07:30-09:00"),
        Case(text: "deep work tomorrow 9am 2 hours", title: "deep work", outcome: "event 2026-12-10 09:00-11:00"),
        Case(text: "run tomorrow 7am 2h", title: "run", outcome: "event 2026-12-10 07:00-09:00"),
        Case(text: "write 1h30m tomorrow 2pm", title: "write", outcome: "event 2026-12-10 14:00-15:30"),
        Case(text: "write tomorrow 2pm for 2 hours", title: "write", outcome: "event 2026-12-10 14:00-16:00"),
        Case(text: "break in 2 hours", title: "break", outcome: "event 2026-12-09 12:00-13:00"),
        Case(text: "reminder in an hour", title: "reminder", outcome: "event 2026-12-09 11:00-12:00"),
        Case(text: "check in 30 minutes", title: "check", outcome: "event 2026-12-09 10:30-11:30"),
        Case(text: "ski trip dec 11-13", title: "ski trip", outcome: "allDay 2026-12-11..2026-12-13"),
        Case(text: "offsite all day fri", title: "offsite", outcome: "allDay 2026-12-11..2026-12-11"),
        Case(text: "conference dec 30-jan 2", title: "conference", outcome: "allDay 2026-12-30..2027-01-02"),
        Case(text: "standup fri", title: "standup", outcome: "todo due 2026-12-11"),
        Case(text: "review wed", title: "review", outcome: "todo due 2026-12-09"),
        Case(text: "taxes 11th", title: "taxes", outcome: "todo due 2026-12-11"),
        Case(text: "rent 5th", title: "rent", outcome: "todo due 2027-01-05"),
        Case(text: "pick up in 3 days", title: "pick up", outcome: "todo due 2026-12-12"),
        Case(text: "plan in a week", title: "plan", outcome: "todo due 2026-12-16"),
        Case(text: "workout 45m", title: "workout", outcome: "todo est 45m"),
        Case(text: "buy milk", title: "buy milk", outcome: "todo"),
        Case(text: "buy milk tomorrow", title: "buy milk", outcome: "todo due 2026-12-10"),
        Case(text: "#todo call bank fri 3pm", title: "call bank", outcome: "todo due 2026-12-11 15:00"),
        Case(text: "todo: renew passport dec 20", title: "renew passport", outcome: "todo due 2026-12-20"),
        Case(text: "email report by fri", title: "email report", outcome: "todo due 2026-12-11"),
        Case(text: "LUNCH WITH SAM FRI 1PM", title: "LUNCH WITH SAM", outcome: "event 2026-12-11 13:00-14:00"),
    ]

    @Test(arguments: cases)
    func `a phrase parses to its title and when`(example: Case) {
        let add = QuickAddFixture.parse(example.text)
        #expect(add.title == example.title)
        #expect(QuickAddFixture.describe(add) == example.outcome)
    }
}

struct QuickAddRollForwardTests {
    static let fridayAfternoon = localDate("2026-12-11 15:00", in: QuickAddFixture.zone)

    @Test(arguments: [
        ("fri 1pm", "event 2026-12-18 13:00-14:00"),
        ("fri 5pm", "event 2026-12-11 17:00-18:00"),
        ("fri", "todo due 2026-12-11"),
        ("1pm", "event 2026-12-12 13:00-14:00"),
        ("today 9am", "event 2026-12-11 09:00-10:00"),
        ("next fri 9am", "event 2026-12-18 09:00-10:00"),
        ("dec 5 9am", "event 2027-12-05 09:00-10:00"),
        ("dec 11 9am", "event 2026-12-11 09:00-10:00"),
    ])
    func `a time already past rolls to the next occurrence only when the date is implied`(text: String, outcome: String) {
        let add = QuickAddFixture.parse(text, now: Self.fridayAfternoon)
        #expect(QuickAddFixture.describe(add) == outcome)
    }
}

struct QuickAddDaylightSavingTests {
    let zone = QuickAddFixture.zone
    let beforeSpringForward = localDate("2026-03-06 12:00", in: QuickAddFixture.zone)
    let beforeFallBack = localDate("2026-10-30 12:00", in: QuickAddFixture.zone)

    func timedRange(_ text: String, now: Date) throws -> TimedRange {
        guard case .event(.timed(let range)) = QuickAddFixture.parse(text, now: now).kind else {
            throw TestError.notATimedEvent(text)
        }
        return range
    }

    enum TestError: Error { case notATimedEvent(String) }

    @Test func `a range across the spring-forward gap lasts the real elapsed time`() throws {
        let range = try timedRange("mar 8 1am-4am", now: beforeSpringForward)
        #expect(localText(range.start, in: zone) == "2026-03-08 01:00")
        #expect(localText(range.end, in: zone) == "2026-03-08 04:00")
        #expect(range.end.timeIntervalSince(range.start) == 7200)
    }

    @Test func `a length that crosses the spring-forward gap lands on wall time after it`() throws {
        let range = try timedRange("mar 8 1:30am for 1h", now: beforeSpringForward)
        #expect(localText(range.end, in: zone) == "2026-03-08 03:30")
    }

    @Test func `a range across the fall-back hour lasts an hour longer than it reads`() throws {
        let range = try timedRange("nov 1 12am-5am", now: beforeFallBack)
        #expect(localText(range.start, in: zone) == "2026-11-01 00:00")
        #expect(localText(range.end, in: zone) == "2026-11-01 05:00")
        #expect(range.end.timeIntervalSince(range.start) == 6 * 3600)
    }

    @Test func `a length that crosses the repeated hour counts both passes`() throws {
        let range = try timedRange("nov 1 1:30am for 2h", now: beforeFallBack)
        #expect(localText(range.start, in: zone) == "2026-11-01 01:30")
        #expect(localText(range.end, in: zone) == "2026-11-01 02:30")
    }

    @Test func `a weekday time on the spring-forward day keeps its wall time`() throws {
        let range = try timedRange("sun 9am", now: localDate("2026-03-07 12:00", in: zone))
        #expect(localText(range.start, in: zone) == "2026-03-08 09:00")
    }

    @Test func `a relative duration counts elapsed time through the gap`() throws {
        let range = try timedRange("nap in 3 hours", now: localDate("2026-03-07 23:30", in: zone))
        #expect(localText(range.start, in: zone) == "2026-03-08 03:30")
    }
}

struct QuickAddFieldTests {
    @Test func `a location follows at and leaves the title`() {
        let add = QuickAddFixture.parse("lunch at Cafe Roma fri 1pm")
        #expect(add.title == "lunch")
        #expect(add.location == "Cafe Roma")
    }

    @Test func `a location may come last`() {
        let add = QuickAddFixture.parse("dinner fri 7pm at Joe's")
        #expect(add.title == "dinner")
        #expect(add.location == "Joe's")
    }

    @Test(arguments: ["meet at 3pm", "meet at 3:15 pm", "meet at noon"])
    func `at before a time is a time not a place`(text: String) {
        let add = QuickAddFixture.parse(text)
        #expect(add.title == "meet")
        #expect(add.location == nil)
        #expect(QuickAddFixture.describe(add).hasPrefix("event 2026-12-09"))
    }

    @Test func `a todo keeps at in its title`() {
        let add = QuickAddFixture.parse("Buy milk at Costco")
        #expect(add.title == "Buy milk at Costco")
        #expect(add.location == nil)
    }

    @Test func `guests come from with and an email list`() {
        let one = QuickAddFixture.parse("coffee fri 10am with ann@x.com")
        #expect(one.title == "coffee")
        #expect(one.guests.map(\.rawValue) == ["ann@x.com"])
        let many = QuickAddFixture.parse("sync fri 10am with ann@x.com, bob@y.org and cy@z.io")
        #expect(many.guests.map(\.rawValue) == ["ann@x.com", "bob@y.org", "cy@z.io"])
        #expect(many.title == "sync")
    }

    @Test func `with a name that is not an email stays in the title`() {
        let add = QuickAddFixture.parse("lunch with sam fri 1pm")
        #expect(add.guests.isEmpty)
        #expect(add.title == "lunch with sam")
    }

    @Test func `plus meet requests a conference`() {
        let add = QuickAddFixture.parse("sync fri 10am +meet")
        #expect(add.title == "sync")
        #expect(add.conference == .requested(.googleMeet))
    }

    @Test func `a calendar hint matches by name ignoring case and prefix`() {
        #expect(QuickAddFixture.parse("lunch fri 1pm @work").calendar == QuickAddFixture.work)
        #expect(QuickAddFixture.parse("lunch fri 1pm @PERS").calendar == QuickAddFixture.personal)
    }

    @Test func `an unknown calendar hint stays in the title`() {
        let add = QuickAddFixture.parse("lunch fri 1pm @nowhere")
        #expect(add.calendar == nil)
        #expect(add.title == "lunch @nowhere")
    }

    @Test func `matched tokens carry their ranges for highlighting`() {
        let text = "lunch with sam fri 1pm 45m @work"
        let add = QuickAddFixture.parse(text)
        let tokens = add.tokens.map { "\(text[$0.range])=\($0.meaning)" }
        #expect(tokens == ["fri=date", "1pm=time", "45m=length", "@work=calendar"])
    }
}

struct QuickAddCommandTests {
    @Test func `a timed phrase builds an event create in the hinted calendar`() throws {
        let add = QuickAddFixture.parse("lunch at Cafe fri 1pm with ann@x.com +meet @work")
        guard case .event(.create(let draft))? = add.command else { throw CommandMismatch.notAnEventCreate }
        #expect(draft.calendar == QuickAddFixture.work.id)
        #expect(draft.title == "lunch")
        #expect(draft.location == "Cafe")
        #expect(draft.attendees.map(\.email.rawValue) == ["ann@x.com"])
        #expect(draft.conference == .requested(.googleMeet))
        #expect(draft.time == add.timedKind)
    }

    @Test func `an event without a hint uses the default calendar`() throws {
        guard case .event(.create(let draft))? = QuickAddFixture.parse("lunch fri 1pm").command else { throw CommandMismatch.notAnEventCreate }
        #expect(draft.calendar == QuickAddFixture.personal.id)
    }

    @Test func `an event with no calendars has no command yet`() {
        #expect(QuickAddFixture.parse("lunch fri 1pm", calendars: []).command == nil)
    }

    @Test func `a phrase with no title has no command yet`() {
        #expect(QuickAddFixture.parse("fri 1pm").command == nil)
        #expect(QuickAddFixture.parse("").command == nil)
    }

    @Test func `a phrase with no time builds a todo create`() throws {
        guard case .todo(.create(let draft))? = QuickAddFixture.parse("buy milk tomorrow").command else { throw CommandMismatch.notATodoCreate }
        #expect(draft.title == "buy milk")
        #expect(draft.due == TodoDue.day(CivilDate("2026-12-10")!))
    }

    @Test func `a todo with a length keeps it as the estimate`() throws {
        guard case .todo(.create(let draft))? = QuickAddFixture.parse("workout 45m").command else { throw CommandMismatch.notATodoCreate }
        #expect(draft.estimate == .seconds(45 * 60))
    }

    enum CommandMismatch: Error { case notAnEventCreate, notATodoCreate }

    @Test(arguments: [
        ("", ""), ("   ", ""), ("@", "@"), ("at", "at"), ("every", "every"), ("99/99", "99/99"),
        ("13pm", "13pm"), ("2026-13-45", "2026-13-45"), ("in a bit", "in a bit"), ("with @", "with @"),
        ("😀 fri 1pm 😀", "😀 😀"),
    ])
    func `unparseable text never fails and stays in the title`(text: String, title: String) {
        let add = QuickAddFixture.parse(text)
        #expect(add.title == title)
    }
}

extension QuickAdd {
    var timedKind: EventTime? {
        if case .event(let time) = kind { time } else { nil }
    }
}
