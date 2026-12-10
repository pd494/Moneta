import Foundation
import Testing

@testable import Moneta

let sample = """
    BEGIN:VCALENDAR\r
    BEGIN:VEVENT\r
    UID:one@example.com\r
    DTSTART;TZID=America/New_York:20270314T090000\r
    DTEND;TZID=America/New_York:20270314T100000\r
    SUMMARY:Standup\\, daily\r
    DESCRIPTION:line one\\nline two with a folded\r
     tail\r
    BEGIN:VALARM\r
    DESCRIPTION:alarm text\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:two@example.com\r
    DTSTART;VALUE=DATE:20270704\r
    DTEND;VALUE=DATE:20270706\r
    SUMMARY:Holiday\r
    RRULE:FREQ=YEARLY\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:three@example.com\r
    DTSTART:20270601T120000Z\r
    END:VEVENT\r
    END:VCALENDAR\r

    """

@Test func readsTimedAllDayAndUTCEvents() throws {
    let events = try parseICalendar(sample, defaultZone: losAngeles)
    #expect(events.count == 3)
    #expect(events[0]["iCalUID"]?.string == "one@example.com")
    #expect(events[0]["summary"]?.string == "Standup, daily")
    #expect(events[0]["description"]?.string == "line one\nline two with a folded" + "tail")
    #expect(events[0]["start"]?["dateTime"]?.string == "2027-03-14T09:00:00")
    #expect(events[0]["start"]?["timeZone"]?.string == "America/New_York")
    #expect(events[1]["start"]?["date"]?.string == "2027-07-04")
    #expect(events[1]["end"]?["date"]?.string == "2027-07-06")
    #expect(events[1]["recurrence"]?[0]?.string == "RRULE:FREQ=YEARLY")
    #expect(events[2]["start"]?["dateTime"]?.string == "2027-06-01T12:00:00Z")
    #expect(events[2]["end"]?["dateTime"]?.string == "2027-06-01T12:00:00Z")
}

@Test func anEventWithoutTimeZoneUsesTheDefaultZone() throws {
    let text = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000\nDTEND:20270601T130000\nEND:VEVENT\n"
    #expect(try parseICalendar(text, defaultZone: losAngeles)[0]["start"]?["timeZone"]?.string == "America/Los_Angeles")
}

@Test func anAllDayEventWithoutEndLastsOneDay() throws {
    let text = "BEGIN:VEVENT\nUID:a\nDTSTART;VALUE=DATE:20271231\nEND:VEVENT\n"
    #expect(try parseICalendar(text, defaultZone: losAngeles)[0]["end"]?["date"]?.string == "2028-01-01")
}

@Test func writingThenReadingKeepsTheEvent() throws {
    let json = """
        [{"id":"a","iCalUID":"a@google.com","summary":"Café 🎉; one, two\\nthree \(String(repeating: "x", count: 100))",
        "start":{"dateTime":"2027-03-14T13:00:00Z","timeZone":"America/New_York"},
        "end":{"dateTime":"2027-03-14T14:00:00Z","timeZone":"America/New_York"}},
        {"id":"b","summary":"Day","start":{"date":"2027-07-04"},"end":{"date":"2027-07-05"},"recurrence":["RRULE:FREQ=DAILY"]}]
        """
    let events = try decode([Event].self, json)
    let text = formatICalendar(events)
    for line in text.components(separatedBy: "\r\n") { #expect(line.utf8.count <= 75) }
    #expect(text.contains("DTSTART;TZID=America/New_York:20270314T090000\r\n"))
    #expect(text.contains("DTSTART;VALUE=DATE:20270704\r\n"))
    let read = try parseICalendar(text, defaultZone: losAngeles)
    #expect(read[0]["iCalUID"]?.string == "a@google.com")
    #expect(read[0]["summary"]?.string == events[0].summary)
    #expect(read[0]["start"]?["dateTime"]?.string == "2027-03-14T09:00:00")
    #expect(read[1]["end"]?["date"]?.string == "2027-07-05")
    #expect(read[1]["recurrence"]?[0]?.string == "RRULE:FREQ=DAILY")
}

@Test func readsADurationAndARecurrenceID() throws {
    let text = "BEGIN:VEVENT\nUID:a\nRECURRENCE-ID;TZID=America/New_York:20270602T090000\nDTSTART:20270601T230000Z\nDURATION:P1DT1H30M\nEND:VEVENT\n"
    let event = try parseICalendar(text, defaultZone: losAngeles)[0]
    #expect(event["end"]?["dateTime"]?.string == "2027-06-03T00:30:00Z")
    #expect(event["start"]?["timeZone"]?.string == "UTC")
    #expect(event["originalStartTime"]?["dateTime"]?.string == "2027-06-02T09:00:00")
}

@Test func aBadZoneStopsTheWholeFileAndNamesTheZone() {
    let outlook = #"DTSTART;TZID="(UTC-05:00) Eastern Time (US & Canada)":20270601T090000"#
    let text = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000Z\nEND:VEVENT\nBEGIN:VEVENT\nUID:b\n\(outlook)\nEND:VEVENT\n"
    #expect {
        try parseICalendar(text, defaultZone: losAngeles)
    } throws: {
        ($0 as? HTTPError)?.message.contains(#""(UTC-05:00) Eastern Time (US & Canada)""#) == true
    }
    let exdate = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000Z\nEXDATE;TZID=Nowhere/Land:20270602T120000\nEND:VEVENT\n"
    #expect(throws: HTTPError.self) { try parseICalendar(exdate, defaultZone: losAngeles) }
}

@Test func anEventWithoutAStartStopsTheFile() {
    #expect(throws: HTTPError.self) { try parseICalendar("BEGIN:VEVENT\nUID:a\nSUMMARY:x\nEND:VEVENT\n", defaultZone: losAngeles) }
}

@Test func aCancelledInstanceStaysCancelled() throws {
    let text = """
        BEGIN:VEVENT
        UID:a
        RECURRENCE-ID;TZID=America/New_York:20270602T090000
        DTSTART;TZID=America/New_York:20270602T090000
        DTEND;TZID=America/New_York:20270602T100000
        STATUS:CANCELLED
        END:VEVENT
        BEGIN:VEVENT
        UID:b
        DTSTART:20270602T090000Z
        STATUS:CONFIRMED
        END:VEVENT
        """
    let events = try parseICalendar(text, defaultZone: losAngeles)
    #expect(events[0]["status"]?.string == "cancelled")
    #expect(events[0]["originalStartTime"]?["dateTime"]?.string == "2027-06-02T09:00:00")
    #expect(events[1]["status"] == nil)
}

@Test func exportWritesDeletedInstancesAsEXDATEAndMovedOnesWithRecurrenceID() throws {
    let json = """
        [{"id":"s","iCalUID":"s@google.com","summary":"Series","recurrence":["RRULE:FREQ=DAILY;COUNT=4"],
        "start":{"dateTime":"2027-03-01T17:00:00Z","timeZone":"America/Los_Angeles"},
        "end":{"dateTime":"2027-03-01T18:00:00Z","timeZone":"America/Los_Angeles"}},
        {"id":"s_2","iCalUID":"s@google.com","recurringEventId":"s","summary":"Moved",
        "originalStartTime":{"dateTime":"2027-03-02T17:00:00Z","timeZone":"America/Los_Angeles"},
        "start":{"dateTime":"2027-03-02T19:00:00Z","timeZone":"America/Los_Angeles"},
        "end":{"dateTime":"2027-03-02T20:00:00Z","timeZone":"America/Los_Angeles"}},
        {"id":"s_3","iCalUID":"s@google.com","recurringEventId":"s","status":"cancelled",
        "originalStartTime":{"dateTime":"2027-03-03T17:00:00Z","timeZone":"America/Los_Angeles"},
        "start":{"dateTime":"2027-03-03T17:00:00Z","timeZone":"America/Los_Angeles"},
        "end":{"dateTime":"2027-03-03T18:00:00Z","timeZone":"America/Los_Angeles"}},
        {"id":"d","status":"cancelled","recurringEventId":"s",
        "originalStartTime":{"date":"2027-03-04"},"start":{"date":"2027-03-04"},"end":{"date":"2027-03-05"}}]
        """
    let text = formatICalendar(try decode([Event].self, json))
    #expect(text.components(separatedBy: "BEGIN:VEVENT").count == 3)
    #expect(text.contains("RRULE:FREQ=DAILY;COUNT=4\r\nEXDATE;TZID=America/Los_Angeles:20270303T090000\r\n"))
    #expect(text.contains("EXDATE;VALUE=DATE:20270304\r\n"))
    #expect(text.contains("RECURRENCE-ID;TZID=America/Los_Angeles:20270302T090000\r\n"))
    let read = try parseICalendar(text, defaultZone: losAngeles)
    #expect(read[0]["recurrence"]?[1]?.string == "EXDATE;TZID=America/Los_Angeles:20270303T090000")
    #expect(read[1]["originalStartTime"]?["dateTime"]?.string == "2027-03-02T09:00:00")
}

@Test func exportDropsControlCharactersFromText() throws {
    let json = """
        [{"id":"a","summary":"x\\u001b[31m\\u009b\\u007fy","description":"d\\u0007\\r\\ne","location":"l\\u0000",
        "start":{"date":"2027-07-04"},"end":{"date":"2027-07-05"}}]
        """
    let text = formatICalendar(try decode([Event].self, json))
    #expect(text.contains("SUMMARY:x[31my\r\n"))
    #expect(text.contains("DESCRIPTION:d\\ne\r\n"))
    #expect(text.contains("LOCATION:l\r\n"))
}

@Test func exportDropsControlCharactersAndLineBreaksFromEveryLine() throws {
    let json = """
        [{"id":"a","iCalUID":"u\\u001b[2J\\nBEGIN:VEVENT\\u009b","recurrence":["RRULE:FREQ=DAILY\\u0007"],
        "start":{"dateTime":"2027-07-04T09:00:00-07:00","timeZone":"America/Los_Angeles"},"end":{"dateTime":"2027-07-04T10:00:00-07:00","timeZone":"America/Los_Angeles"}}]
        """
    let text = formatICalendar(try decode([Event].self, json))
    #expect(text.contains("UID:u[2JBEGIN:VEVENT\r\n"))
    #expect(text.contains("RRULE:FREQ=DAILY\r\n"))
    #expect(text.components(separatedBy: "BEGIN:VEVENT").count == 3)
}
