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
    let events = try ICS(defaultZone: losAngeles).parse(sample)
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

@Test func aFloatingTimeUsesTheDefaultZoneAndADayWithoutEndLastsOneDay() throws {
    let text = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000\nEND:VEVENT\nBEGIN:VEVENT\nUID:b\nDTSTART;VALUE=DATE:20271231\nEND:VEVENT\n"
    let events = try ICS(defaultZone: losAngeles).parse(text)
    #expect(events[0]["start"]?["timeZone"]?.string == "America/Los_Angeles")
    #expect(events[1]["end"]?["date"]?.string == "2028-01-01")
}

@Test func writingThenReadingKeepsTheEvent() throws {
    let json = """
        [{"id":"a","iCalUID":"a@google.com","summary":"Café 🎉; one, two\\nthree \(String(repeating: "x", count: 100))",
        "start":{"dateTime":"2027-03-14T13:00:00Z","timeZone":"America/New_York"},
        "end":{"dateTime":"2027-03-14T14:00:00Z","timeZone":"America/New_York"}},
        {"id":"b","summary":"Day","start":{"date":"2027-07-04"},"end":{"date":"2027-07-05"},"recurrence":["RRULE:FREQ=DAILY"]}]
        """
    let events = try decode([Event].self, json)
    let text = try ICS.format(events)
    for line in text.components(separatedBy: "\r\n") { #expect(line.utf8.count <= 75) }
    #expect(text.contains("DTSTART;TZID=America/New_York:20270314T090000\r\n"))
    #expect(text.contains("DTSTART;VALUE=DATE:20270704\r\n"))
    let read = try ICS(defaultZone: losAngeles).parse(text)
    #expect(read[0]["iCalUID"]?.string == "a@google.com")
    #expect(read[0]["summary"]?.string == events[0].summary)
    #expect(read[0]["start"]?["dateTime"]?.string == "2027-03-14T09:00:00")
    #expect(read[1]["end"]?["date"]?.string == "2027-07-05")
    #expect(read[1]["recurrence"]?[0]?.string == "RRULE:FREQ=DAILY")
}

@Test func readsADurationAndARecurrenceID() throws {
    let text = "BEGIN:VEVENT\nUID:a\nRECURRENCE-ID;TZID=America/New_York:20270602T090000\nDTSTART:20270601T230000Z\nDURATION:P1DT1H30M\nEND:VEVENT\n"
    let event = try ICS(defaultZone: losAngeles).parse(text)[0]
    #expect(event["end"]?["dateTime"]?.string == "2027-06-03T00:30:00Z")
    #expect(event["start"]?["timeZone"]?.string == "UTC")
    #expect(event["originalStartTime"]?["dateTime"]?.string == "2027-06-02T09:00:00")
}

@Test func aBadZoneStopsTheWholeFileAndNamesTheZone() {
    let outlook = #"DTSTART;TZID="(UTC-05:00) Eastern Time (US & Canada)":20270601T090000"#
    let text = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000Z\nEND:VEVENT\nBEGIN:VEVENT\nUID:b\n\(outlook)\nEND:VEVENT\n"
    #expect {
        try ICS(defaultZone: losAngeles).parse(text)
    } throws: {
        ($0 as? HTTPError)?.message.contains(#""(UTC-05:00) Eastern Time (US & Canada)""#) == true
    }
    let exdate = "BEGIN:VEVENT\nUID:a\nDTSTART:20270601T120000Z\nEXDATE;TZID=Nowhere/Land:20270602T120000\nEND:VEVENT\n"
    #expect(throws: HTTPError.self) { try ICS(defaultZone: losAngeles).parse(exdate) }
}

@Test func anEventWithoutAStartStopsTheFile() {
    #expect(throws: HTTPError.self) { try ICS(defaultZone: losAngeles).parse("BEGIN:VEVENT\nUID:a\nSUMMARY:x\nEND:VEVENT\n") }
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
        """
    let events = try ICS(defaultZone: losAngeles).parse(text)
    #expect(events[0]["status"]?.string == "cancelled")
    #expect(events[0]["originalStartTime"]?["dateTime"]?.string == "2027-06-02T09:00:00")
}

@Test func exportDropsControlCharactersAndLineBreaksFromEveryLine() throws {
    let json = """
        [{"id":"a","iCalUID":"u\\u001b[2J\\nBEGIN:VEVENT\\u009b","recurrence":["RRULE:FREQ=DAILY\\u0007"],
        "start":{"dateTime":"2027-07-04T09:00:00-07:00","timeZone":"America/Los_Angeles"},"end":{"dateTime":"2027-07-04T10:00:00-07:00","timeZone":"America/Los_Angeles"}}]
        """
    let text = try ICS.format(try decode([Event].self, json))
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
        ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=Sam:MailTo:sam@example.com
        ATTENDEE;role=opt-participant;partstat=needs-action:pat@example.com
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
    let event = try ICS(defaultZone: losAngeles).parse(ics)[0]
    #expect(event["summary"]?.string == "Planning" && event["description"] == nil)
    #expect(event["organizer"] == nil)
    #expect(try text(event["attendees"]) == #"[{"displayName":"Sam","email":"sam@example.com","responseStatus":"accepted"},{"email":"pat@example.com","optional":true,"responseStatus":"needsAction"}]"#)
    #expect(try text(event["reminders"]) == #"{"overrides":[{"method":"email","minutes":90},{"method":"popup","minutes":1440}],"useDefault":false}"#)
}

@Test func exportWritesTheOrganizerAndEachGuestsAnswer() throws {
    let json = """
        [{"id":"g","summary":"Guests","start":{"date":"2027-03-15"},"end":{"date":"2027-03-16"},
        "organizer":{"email":"jane@example.com","displayName":"Jane"},
        "attendees":[{"email":"sam@example.com","displayName":"Sam","optional":true,"responseStatus":"declined"},
        {"email":"pat@example.com","displayName":"Pat","responseStatus":"accepted"}]}]
        """
    let ics = try ICS.format(try decode([Event].self, json)).replacingOccurrences(of: "\r\n ", with: "")
    #expect(ics.contains("ORGANIZER;CN=\"Jane\":mailto:jane@example.com\r\n"))
    #expect(ics.contains("ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=DECLINED;CN=\"Sam\":mailto:sam@example.com\r\n"))
    #expect(ics.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=\"Pat\":mailto:pat@example.com\r\n"))
}

@Test func exportWritesEachReminderAsAnAlarmAndReadsThemBack() throws {
    let json = """
        [{"id":"r","summary":"Reminders","start":{"dateTime":"2027-03-14T13:00:00Z","timeZone":"America/New_York"},
        "end":{"dateTime":"2027-03-14T14:00:00Z","timeZone":"America/New_York"},
        "reminders":{"useDefault":false,"overrides":[{"method":"popup","minutes":10},{"method":"email","minutes":1440}]}},
        {"id":"d","summary":"Default","start":{"date":"2027-03-15"},"end":{"date":"2027-03-16"},"reminders":{"useDefault":true}}]
        """
    let ics = try ICS.format(try decode([Event].self, json)).replacingOccurrences(of: "\r\n ", with: "")
    #expect(ics.contains("BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminders\r\nTRIGGER:-PT10M\r\nEND:VALARM\r\n"))
    #expect(ics.contains("BEGIN:VALARM\r\nACTION:EMAIL\r\nDESCRIPTION:Reminders\r\nSUMMARY:Reminders\r\nTRIGGER:-PT1440M\r\nEND:VALARM\r\n"))
    #expect(ics.components(separatedBy: "BEGIN:VALARM").count == 3)
    let read = try ICS(defaultZone: losAngeles).parse(ics)
    #expect(try text(read[0]["reminders"]) == #"{"overrides":[{"method":"popup","minutes":10},{"method":"email","minutes":1440}],"useDefault":false}"#)
    #expect(read[1]["reminders"] == nil)
}

private func reminders(_ alarms: [String], start: String = "DTSTART:20270601T120000Z\nDTEND:20270601T130000Z") throws -> String? {
    let body = alarms.map { "BEGIN:VALARM\nTRIGGER\($0)\nEND:VALARM\n" }.joined()
    let event = try ICS(defaultZone: losAngeles).parse("BEGIN:VEVENT\nUID:a\n\(start)\n\(body)END:VEVENT\n")[0]
    return try event["reminders"].map { try text($0) }
}

@Test func alarmsBecomeAtMostFiveRemindersCountedFromTheStart() throws {
    let stored = try #require(try reminders((1...7).map { ":-PT\($0)M" }))
    #expect(stored.components(separatedBy: "popup").count == 6 && !stored.contains(#""minutes":6"#))
    #expect(try reminders([":PT0S"]) == #"{"overrides":[{"method":"popup","minutes":0}],"useDefault":false}"#)
    let absolute = try reminders([";VALUE=DATE-TIME:20270601T113000Z", ";VALUE=DATE-TIME:20270601T120500Z"])
    #expect(absolute == #"{"overrides":[{"method":"popup","minutes":30}],"useDefault":false}"#)
    #expect(try reminders([";RELATED=END:-PT90M", ";RELATED=END:-PT5M"]) == #"{"overrides":[{"method":"popup","minutes":30}],"useDefault":false}"#)
}

@Test func anAlarmMoreThanFourWeeksAheadStopsTheWholeFile() throws {
    #expect { try reminders([":-P5W"]) } throws: { ($0 as? HTTPError)?.message.contains("Nothing was imported") == true }
    #expect(try reminders([":-P4W"]) == #"{"overrides":[{"method":"popup","minutes":40320}],"useDefault":false}"#)
}

@Test func importReadsSeriesBeforeTheirExceptions() throws {
    let text = """
        BEGIN:VEVENT
        UID:a
        RECURRENCE-ID;TZID=America/New_York:20270601T090000
        DTSTART;TZID=America/New_York:20270601T080000
        END:VEVENT
        BEGIN:VEVENT
        UID:a
        DTSTART;TZID=America/New_York:20270601T090000
        RRULE:FREQ=DAILY
        END:VEVENT
        """
    let events = try ICS(defaultZone: losAngeles).parse(text)
    #expect(events.map { $0["originalStartTime"] == nil } == [true, false])
}

@Test func exportDefinesEachZoneItUsesFromItsTransitions() throws {
    let json = """
        [{"id":"a","start":{"dateTime":"2027-03-10T14:00:00Z","timeZone":"America/New_York"},"end":{"dateTime":"2027-03-10T15:00:00Z","timeZone":"America/New_York"}},
        {"id":"b","start":{"dateTime":"2027-03-20T13:00:00Z","timeZone":"Asia/Kolkata"},"end":{"dateTime":"2027-03-20T14:00:00Z","timeZone":"Asia/Kolkata"}},
        {"id":"c","start":{"dateTime":"2027-03-21T13:00:00Z"},"end":{"dateTime":"2027-03-21T14:00:00Z"}}]
        """
    let ics = try ICS.format(try decode([Event].self, json))
    let newYork = """
        BEGIN:VTIMEZONE\r
        TZID:America/New_York\r
        BEGIN:STANDARD\r
        DTSTART:20261101T020000\r
        TZOFFSETFROM:-0400\r
        TZOFFSETTO:-0500\r
        TZNAME:EST\r
        END:STANDARD\r
        BEGIN:DAYLIGHT\r
        DTSTART:20270314T020000\r
        TZOFFSETFROM:-0500\r
        TZOFFSETTO:-0400\r
        TZNAME:EDT\r
        END:DAYLIGHT\r
        END:VTIMEZONE\r

        """
    #expect(ics.contains(newYork))
    #expect(ics.contains("TZID:Asia/Kolkata\r\nBEGIN:STANDARD\r\nDTSTART:19451015T000000\r\nTZOFFSETFROM:+0630\r\nTZOFFSETTO:+0530\r\n"))
    #expect(ics.components(separatedBy: "BEGIN:VTIMEZONE").count == 3)
    let zonesEnd = try #require(ics.range(of: "END:VTIMEZONE"))
    let firstEvent = try #require(ics.range(of: "BEGIN:VEVENT"))
    #expect(zonesEnd.lowerBound < firstEvent.lowerBound)
    #expect(try ICS(defaultZone: losAngeles).parse(ics).count == 3)
}
