import Foundation
import MonetaDomain
import Testing

let interchangeCalendar = CalendarID(account: AccountID("acct")!, remote: "primary")

struct InterchangeICalendarTests {
    private let stamp = Date(timeIntervalSince1970: 1_780_000_000)

    private func roundTrip(_ event: Event) throws -> ImportedEvent {
        let text = ICalendarCodec.encode([event], calendarName: "Work", stamp: stamp)
        let report = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: Zones.zurich)
        #expect(report.skipped.isEmpty)
        return try #require(report.events.first)
    }

    private func event(_ title: String, time: EventTime, role: EventRole = .single) -> Event {
        Event(id: EventID.generate(), calendar: interchangeCalendar, role: role, title: title, time: time)
    }

    @Test func `a timed event survives encode and decode`() throws {
        var source = event("Standup", time: try timedTime("2026-03-02 09:30", hours: 0.5, in: Zones.newYork))
        source.location = "Room 4, Floor 2"
        source.notes = "Agenda;\nitems, notes"
        source.availability = .free
        source.visibility = .private
        source.status = .tentative

        let imported = try roundTrip(source)
        var expected = EventDraft(calendar: interchangeCalendar, title: "Standup", time: source.time)
        expected.location = source.location
        expected.notes = source.notes
        expected.availability = .free
        expected.visibility = .private
        #expect(imported.draft == expected)
        #expect(imported.status == .tentative)
        #expect(imported.uid == source.id.rawValue)
    }

    @Test func `an all-day event survives encode and decode`() throws {
        let source = event("Offsite", time: try allDayTime("2026-05-04", days: 3))
        let text = ICalendarCodec.encode([source], calendarName: "Work", stamp: stamp)
        #expect(text.contains("DTSTART;VALUE=DATE:20260504\r\n"))
        #expect(text.contains("DTEND;VALUE=DATE:20260507\r\n"))
        #expect(try roundTrip(source).draft.time == source.time)
    }

    @Test func `a recurring event keeps its rule and excluded dates`() throws {
        let time = try timedTime("2026-03-02 09:00", in: Zones.newYork)
        let recurrence = try RFC5545.parse(
            ["RRULE:FREQ=WEEKLY;COUNT=5;BYDAY=MO", "EXDATE;TZID=America/New_York:20260309T090000"],
            start: time
        )
        let imported = try roundTrip(event("Weekly", time: time, role: .series(recurrence)))
        #expect(imported.draft.recurrence == recurrence)
        #expect(imported.draft.recurrence?.exclusions.count == 1)
    }

    @Test func `attendees organizer and reminders survive encode and decode`() throws {
        var source = event("Review", time: try timedTime("2026-04-01 15:00", in: Zones.zurich))
        let ada = try #require(EmailAddress("ada@example.com"))
        let bob = try #require(EmailAddress("bob@example.com"))
        source.organizer = Person(email: ada, name: "Ada, Lovelace")
        source.attendees = [
            Attendee(email: ada, name: "Ada, Lovelace", response: Response(.accepted)),
            Attendee(email: bob, name: nil, response: Response(.declined), isOptional: true),
        ]
        source.reminders = .custom(try ReminderSet([Reminder(.popup, minutesBefore: 10), Reminder(.email, minutesBefore: 1440)]))

        let imported = try roundTrip(source)
        #expect(imported.draft.attendees == source.attendees)
        #expect(imported.draft.reminders == source.reminders)
        #expect(imported.organizer == source.organizer)
    }

    @Test func `encoded output follows the RFC 5545 layout`() throws {
        let longTitle = String(repeating: "Planning 🎉 ", count: 20) + "end, done; ok"
        let text = ICalendarCodec.encode([event(longTitle, time: try timedTime("2026-03-02 09:00", in: Zones.newYork))], calendarName: "Work", stamp: stamp)
        let lines = text.components(separatedBy: "\r\n")
        #expect(lines.first == "BEGIN:VCALENDAR")
        #expect(lines.contains("VERSION:2.0"))
        #expect(lines.contains { $0.hasPrefix("PRODID:") })
        #expect(lines.contains { $0.hasPrefix("DTSTART;TZID=America/New_York:20260302T090000") })
        #expect(lines.contains { $0.hasPrefix("DTSTAMP:") && $0.hasSuffix("Z") })
        #expect(lines.allSatisfy { $0.utf8.count <= 75 })
        #expect(!text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        let decoded = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt)
        #expect(decoded.events.first?.draft.title == longTitle)
    }

    @Test func `folded lines and escaped text decode to the original text`() throws {
        let text = [
            "BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VEVENT", "UID:fold-1",
            "DTSTART:20260601T100000Z", "DTEND:20260601T110000Z",
            "SUMMARY:Planning",
            "  review\\, Q3\\; notes\\nline two\\\\done",
            "DESCRIPTION:Part one",
            "\tand part two",
            "END:VEVENT", "END:VCALENDAR",
        ].joined(separator: "\r\n")
        let imported = try #require(try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt).events.first)
        #expect(imported.draft.title == "Planning review, Q3; notes\nline two\\done")
        #expect(imported.draft.notes == "Part oneand part two")
    }

    @Test func `a Google export shaped file imports events and reports skipped ones`() throws {
        let text = """
        BEGIN:VCALENDAR
        PRODID:-//Google Inc//Google Calendar 70.9054//EN
        VERSION:2.0
        CALSCALE:GREGORIAN
        X-WR-CALNAME:Work
        BEGIN:VTIMEZONE
        TZID:America/New_York
        BEGIN:STANDARD
        DTSTART:19701101T020000
        TZOFFSETFROM:-0400
        TZOFFSETTO:-0500
        RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU
        END:STANDARD
        END:VTIMEZONE
        BEGIN:VEVENT
        DTSTART;TZID=America/New_York:20260302T090000
        DTEND;TZID=America/New_York:20260302T093000
        RRULE:FREQ=WEEKLY;BYDAY=MO
        EXDATE;TZID=America/New_York:20260309T090000
        DTSTAMP:20260301T120000Z
        UID:abc123@google.com
        CREATED:20260101T000000Z
        DESCRIPTION:Daily sync
        LOCATION:Zoom
        SEQUENCE:2
        STATUS:CONFIRMED
        SUMMARY:Standup
        TRANSP:OPAQUE
        ORGANIZER;CN=Ada:mailto:ada@example.com
        ATTENDEE;CUTYPE=INDIVIDUAL;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=Bob;X-NUM-GUESTS=0:mailto:bob@example.com
        BEGIN:VALARM
        ACTION:DISPLAY
        DESCRIPTION:This is an event reminder
        TRIGGER:-P0DT0H10M0S
        END:VALARM
        END:VEVENT
        BEGIN:VEVENT
        DTSTART;TZID=America/New_York:20260316T100000
        DTEND;TZID=America/New_York:20260316T103000
        RECURRENCE-ID;TZID=America/New_York:20260316T090000
        UID:abc123@google.com
        SUMMARY:Standup (moved)
        END:VEVENT
        BEGIN:VEVENT
        DTSTART;VALUE=DATE:20260320
        DTEND;VALUE=DATE:20260321
        UID:day456@google.com
        SUMMARY:Holiday
        CLASS:PRIVATE
        TRANSP:TRANSPARENT
        END:VEVENT
        BEGIN:VEVENT
        DTSTART:20260401T120000Z
        DURATION:PT90M
        UID:gone@google.com
        STATUS:CANCELLED
        SUMMARY:Cancelled
        END:VEVENT
        END:VCALENDAR
        """
        let report = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt)
        #expect(report.events.map(\.draft.title) == ["Standup", "Holiday"])
        #expect(report.skipped.map(\.reason) == [.recurrenceOverride, .cancelled])
        #expect(report.skipped.map(\.position) == [2, 4])

        let standup = report.events[0]
        #expect(standup.uid == "abc123@google.com")
        #expect(standup.draft.recurrence?.exclusions.count == 1)
        #expect(standup.draft.reminders == .custom(try ReminderSet([Reminder(.popup, minutesBefore: 10)])))
        #expect(standup.draft.attendees.map(\.email.rawValue) == ["bob@example.com"])
        #expect(standup.draft.attendees.first?.response.answer == .accepted)
        #expect(standup.organizer?.name == "Ada")

        let holiday = report.events[1]
        #expect(holiday.draft.time == (try allDayTime("2026-03-20")))
        #expect(holiday.draft.visibility == .private)
        #expect(holiday.draft.availability == .free)
    }

    @Test func `a New York event on the spring forward day keeps its wall clock times`() throws {
        let text = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:dst
        DTSTART;TZID=America/New_York:20260308T090000
        DTEND;TZID=America/New_York:20260308T100000
        SUMMARY:After the jump
        END:VEVENT
        BEGIN:VEVENT
        UID:across
        DTSTART;TZID=America/New_York:20260308T013000
        DTEND;TZID=America/New_York:20260308T033000
        SUMMARY:Across the jump
        END:VEVENT
        END:VCALENDAR
        """
        let report = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt)
        guard case .timed(let after) = report.events[0].draft.time, case .timed(let across) = report.events[1].draft.time else {
            Issue.record("expected timed events")
            return
        }
        #expect(after.start == Date(timeIntervalSince1970: 1_772_974_800))
        #expect(after.end.timeIntervalSince(after.start) == 3600)
        #expect(across.end.timeIntervalSince(across.start) == 3600)
        #expect(after.startZone == Zones.newYork)
    }

    @Test func `floating times use the default zone and UTC times keep UTC`() throws {
        let text = """
        BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:float
        DTSTART:20260602T140000
        DTEND:20260602T150000
        SUMMARY:Floating
        END:VEVENT
        BEGIN:VEVENT
        UID:utc
        DTSTART:20260602T140000Z
        DTEND:20260602T150000Z
        SUMMARY:Utc
        END:VEVENT
        END:VCALENDAR
        """
        let report = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: Zones.zurich)
        #expect(report.events[0].draft.time == (try timedTime("2026-06-02 14:00", in: Zones.zurich)))
        #expect(report.events[1].draft.time == (try timedTime("2026-06-02 14:00", in: .gmt)))
    }

    @Test func `input over one megabyte is rejected before parsing`() {
        let text = String(repeating: "A", count: ImportReport.maximumInputBytes + 1)
        #expect(throws: InterchangeError.inputTooLarge(bytes: text.utf8.count, limit: ImportReport.maximumInputBytes)) {
            try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt)
        }
    }

    @Test func `text without a calendar or with an open event is a typed error`() {
        #expect(throws: InterchangeError.notACalendar) {
            try ICalendarCodec.decode("hello", calendar: interchangeCalendar, defaultZone: .gmt)
        }
        #expect(throws: InterchangeError.unterminatedComponent("VEVENT")) {
            try ICalendarCodec.decode("BEGIN:VCALENDAR\nBEGIN:VEVENT\nEND:VCALENDAR", calendar: interchangeCalendar, defaultZone: .gmt)
        }
    }

    @Test func `an event with an unknown zone is skipped with its reason`() throws {
        let text = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART;TZID=Mars/Olympus:20260602T140000\nSUMMARY:Bad\nEND:VEVENT\nEND:VCALENDAR"
        let report = try ICalendarCodec.decode(text, calendar: interchangeCalendar, defaultZone: .gmt)
        #expect(report.events.isEmpty)
        #expect(report.skipped.map(\.position) == [1])
        #expect(report.skipped.map(\.reason) == [.unknownTimeZone("Mars/Olympus")])
    }
}
