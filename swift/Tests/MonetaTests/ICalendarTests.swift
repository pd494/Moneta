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

@Test func readsGuestsAndAlarmsButNotTheOrganizerWithoutMixingAlarmTextIntoTheEvent() throws {
    let ics = """
        BEGIN:VEVENT
        UID:a
        DTSTART:20270601T120000Z
        DTEND:20270601T130000Z
        ORGANIZER;CN="Doe; Jane":mailto:jane@example.com
        ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=Sam:mailto:sam@example.com
        ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=NEEDS-ACTION:mailto:pat@example.com
        BEGIN:VALARM
        ACTION:EMAIL
        DESCRIPTION:alarm text
        TRIGGER:-PT1H30M
        END:VALARM
        BEGIN:VALARM
        TRIGGER:-P1D
        END:VALARM
        BEGIN:VALARM
        TRIGGER;RELATED=END:PT5M
        END:VALARM
        SUMMARY:Planning
        END:VEVENT
        """
    let event = try parseICalendar(ics, defaultZone: losAngeles)[0]
    #expect(event["summary"]?.string == "Planning" && event["description"] == nil)
    #expect(event["organizer"] == nil)
    #expect(event["attendees"]?[0]?["email"]?.string == "sam@example.com")
    #expect(event["attendees"]?[0]?["displayName"]?.string == "Sam")
    #expect(event["attendees"]?[0]?["responseStatus"]?.string == "accepted")
    #expect(event["attendees"]?[0]?["optional"] == nil)
    #expect(event["attendees"]?[1]?["optional"] == .bool(true))
    #expect(event["attendees"]?[1]?["responseStatus"]?.string == "needsAction")
    #expect(try text(event["reminders"]) == #"{"overrides":[{"method":"email","minutes":90},{"method":"popup","minutes":1440}],"useDefault":false}"#)
}

@Test func exportWritesTheOrganizerAndEveryGuestAndReadsThemBack() throws {
    let json = """
        [{"id":"g","summary":"Guests","start":{"dateTime":"2027-03-14T13:00:00Z","timeZone":"America/New_York"},
        "end":{"dateTime":"2027-03-14T14:00:00Z","timeZone":"America/New_York"},
        "organizer":{"email":"me@example.com","displayName":"Me, Myself","self":true},
        "attendees":[{"email":"me@example.com","organizer":true,"displayName":"Me, Myself","responseStatus":"accepted"},
        {"email":"sam@example.com","optional":true,"responseStatus":"declined"},{"email":"pat@example.com"}]}]
        """
    let ics = formatICalendar(try decode([Event].self, json)).replacingOccurrences(of: "\r\n ", with: "")
    #expect(ics.contains("ORGANIZER;CN=\"Me, Myself\":mailto:me@example.com\r\n"))
    #expect(ics.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=\"Me, Myself\":mailto:me@example.com\r\n"))
    #expect(ics.contains("ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=DECLINED:mailto:sam@example.com\r\n"))
    #expect(ics.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION:mailto:pat@example.com\r\n"))
    let read = try parseICalendar(ics, defaultZone: losAngeles)[0]
    #expect(read["organizer"] == nil)
    #expect(read["attendees"]?[1]?["optional"] == .bool(true))
    #expect(read["attendees"]?[1]?["responseStatus"]?.string == "declined")
    #expect(read["attendees"]?[2]?["responseStatus"]?.string == "needsAction")
}

@Test func guestRolesAnswersAndAddressesReadWithoutCaseOrAMailtoPrefix() throws {
    let ics = """
        BEGIN:VEVENT
        UID:a
        DTSTART:20270601T120000Z
        DTEND:20270601T130000Z
        ATTENDEE;role=opt-participant;partstat=accepted:MailTo:Sam@example.com
        ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=Declined:pat@example.com
        END:VEVENT
        """
    let event = try parseICalendar(ics, defaultZone: losAngeles)[0]
    #expect(event["attendees"]?[0]?["email"]?.string == "Sam@example.com")
    #expect(event["attendees"]?[0]?["optional"] == .bool(true))
    #expect(event["attendees"]?[0]?["responseStatus"]?.string == "accepted")
    #expect(event["attendees"]?[1]?["email"]?.string == "pat@example.com")
    #expect(event["attendees"]?[1]?["responseStatus"]?.string == "declined")
}

@Test func anAlarmAtTheStartIsAZeroMinuteReminderAndAnAlarmOutsideAnEventIsNotKept() throws {
    let ics = """
        BEGIN:VTODO
        BEGIN:VALARM
        TRIGGER:-PT5M
        END:VALARM
        END:VTODO
        BEGIN:VEVENT
        UID:a
        DTSTART:20270601T120000Z
        DTEND:20270601T130000Z
        BEGIN:VALARM
        TRIGGER:PT0S
        END:VALARM
        END:VEVENT
        """
    let event = try parseICalendar(ics, defaultZone: losAngeles)[0]
    #expect(try text(event["reminders"]) == #"{"overrides":[{"method":"popup","minutes":0}],"useDefault":false}"#)
}

@Test func exportWritesEachReminderAsAnAlarmAndReadsThemBack() throws {
    let json = """
        [{"id":"r","summary":"Reminders","start":{"dateTime":"2027-03-14T13:00:00Z","timeZone":"America/New_York"},
        "end":{"dateTime":"2027-03-14T14:00:00Z","timeZone":"America/New_York"},
        "reminders":{"useDefault":false,"overrides":[{"method":"popup","minutes":10},{"method":"email","minutes":1440}]}},
        {"id":"d","summary":"Default","start":{"date":"2027-03-15"},"end":{"date":"2027-03-16"},"reminders":{"useDefault":true}}]
        """
    let ics = formatICalendar(try decode([Event].self, json)).replacingOccurrences(of: "\r\n ", with: "")
    #expect(ics.contains("BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminders\r\nTRIGGER:-PT10M\r\nEND:VALARM\r\n"))
    #expect(ics.contains("BEGIN:VALARM\r\nACTION:EMAIL\r\nDESCRIPTION:Reminders\r\nSUMMARY:Reminders\r\nTRIGGER:-PT1440M\r\nEND:VALARM\r\n"))
    #expect(ics.components(separatedBy: "BEGIN:VALARM").count == 3)
    let read = try parseICalendar(ics, defaultZone: losAngeles)
    #expect(try text(read[0]["reminders"]) == #"{"overrides":[{"method":"popup","minutes":10},{"method":"email","minutes":1440}],"useDefault":false}"#)
    #expect(read[1]["reminders"] == nil)
}

private func reminders(_ alarms: [String], start: String = "DTSTART:20270601T120000Z\nDTEND:20270601T130000Z") throws -> String? {
    let body = alarms.map { "BEGIN:VALARM\nTRIGGER\($0)\nEND:VALARM\n" }.joined()
    let event = try parseICalendar("BEGIN:VEVENT\nUID:a\n\(start)\n\(body)END:VEVENT\n", defaultZone: losAngeles)[0]
    return try event["reminders"].map { try text($0) }
}

@Test func onlyTheFirstFiveAlarmsAreKept() throws {
    let alarms = (1...7).map { ":-PT\($0)M" }
    let stored = try #require(try reminders(alarms))
    #expect(stored.components(separatedBy: "popup").count == 6)
    #expect(stored.contains(#""minutes":5"#) && !stored.contains(#""minutes":6"#))
}

@Test func anAbsoluteAlarmCountsMinutesFromTheStart() throws {
    let stored = try reminders([";VALUE=DATE-TIME:20270601T113000Z", ";VALUE=DATE-TIME:20270601T120000Z", ";VALUE=DATE-TIME:20270601T120500Z"])
    #expect(stored == #"{"overrides":[{"method":"popup","minutes":30},{"method":"popup","minutes":0}],"useDefault":false}"#)
}

@Test func anAlarmRelatedToTheEndCountsFromTheStart() throws {
    let stored = try reminders([";RELATED=END:-PT90M", ";RELATED=END:-PT5M"])
    #expect(stored == #"{"overrides":[{"method":"popup","minutes":30}],"useDefault":false}"#)
}
