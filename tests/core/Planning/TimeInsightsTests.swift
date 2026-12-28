import Foundation
import Testing

@testable import Moneta

func booked(_ id: String, _ start: String, _ end: String, _ fields: String = "", in calendar: String = "work") throws -> Event {
    try decode(Event.self, #"{"id":"\#(id)","calendar":"\#(calendar)","start":\#(timed(start)),"end":\#(timed(end))\#(fields.isEmpty ? "" : "," + fields)}"#)
}

func slot(_ id: String, _ start: String, _ end: String, _ fields: String = "", in calendar: String = "work") throws -> Event {
    try booked(id, "2041-03-04 \(start)", "2041-03-04 \(end)", fields, in: calendar)
}

func insights(_ events: [Event]) throws -> Insights {
    let entries = try decode(
        [CalendarListEntry].self,
        ##"[{"id":"work","summary":"Work","backgroundColor":"#111111"},{"id":"home","summary":"Home","backgroundColor":"#222222"}]"##)
    let palette = try decode(Palette.self, ##"{"calendar":{},"event":{"5":{"background":"#fbd75b","foreground":"#1d1d1d"}}}"##)
    return try Insights(events: events, from: at("2041-03-03", newYork), to: at("2041-03-10", newYork), calendars: entries, palette: palette)
}

func party(_ me: String?, _ others: String...) -> String {
    var guests = others.map { $0.hasPrefix("{") ? $0 : #"{"email":"\#($0)"}"# }
    guard let me else { return #""organizer":{"email":"me@example.com","self":true},"attendees":[\#(guests.joined(separator: ","))]"# }
    guests.insert(#"{"email":"me@example.com","self":true,"responseStatus":"\#(me)"}"#, at: 0)
    return #""attendees":[\#(guests.joined(separator: ","))]"#
}

let room = #"{"email":"room@resource.calendar.google.com","resource":true}"#

@Test func aMeetingNeedsYesAnotherGuestBusyAndUnderEightHours() throws {
    let counted = try [
        slot("yes", "09:00", "10:00", party("accepted", "sam@example.com")),
        slot("organizer", "11:00", "12:00", party(nil, "sam@example.com")),
    ]
    #expect(try insights(counted).meetingHours == 2)

    let ignored = try [
        slot("alone", "09:00", "10:00"),
        slot("self", "09:00", "10:00", party("accepted")),
        slot("room", "09:00", "10:00", party("accepted", room)),
        slot("free", "09:00", "10:00", #""transparency":"transparent","# + party("accepted", "sam@example.com")),
        slot("tentative", "09:00", "10:00", party("tentative", "sam@example.com")),
        slot("declined", "09:00", "10:00", party("declined", "sam@example.com")),
        slot("not mine", "09:00", "10:00", #""organizer":{"email":"boss@example.com"},"attendees":[{"email":"boss@example.com"},{"email":"sam@example.com"}]"#),
        slot("eight hours", "09:00", "17:00", party("accepted", "sam@example.com")),
        decode(Event.self, #"{"id":"day","calendar":"work","start":{"date":"2041-03-04"},"end":{"date":"2041-03-05"},"# + party("accepted", "sam@example.com") + "}"),
    ]
    for event in ignored {
        let result = try insights([event])
        #expect(result.meetingHours == 0 && result.needResponseHours == 0, "\(event.id)")
    }
    let almost = try insights([slot("almost", "09:00", "16:59", party("accepted", "sam@example.com"))])
    #expect((almost.meetingHours * 60).rounded() == 7 * 60 + 59)
}

@Test func needToRespondHoldsUnansweredMeetingsButNotMaybe() throws {
    let result = try insights([
        slot("none", "09:00", "10:00", party("needsAction", "sam@example.com")),
        slot("blank", "11:00", "12:30", #""attendees":[{"email":"me@example.com","self":true},{"email":"sam@example.com"}]"#),
        slot("maybe", "13:00", "14:00", party("tentative", "sam@example.com")),
        slot("yes", "15:00", "16:00", party("accepted", "sam@example.com")),
        slot("overlap", "09:30", "10:30", party("needsAction", "kim@example.com")),
    ])
    #expect(result.needResponseHours == 3)
    #expect(result.meetingHours == 1)
}

@Test func overlapsCountOnceAndOneOnOneTimeWinsOverGroupTime() throws {
    let groups = try insights([
        slot("a", "09:00", "11:00", party("accepted", "sam@example.com", "kim@example.com")),
        slot("b", "10:00", "12:00", party("accepted", "sam@example.com", "lee@example.com")),
        slot("c", "09:30", "10:30", party("accepted", "ann@example.com", "bob@example.com")),
        slot("room", "14:00", "15:00", party("accepted", "sam@example.com", room)),
    ])
    #expect(groups.meetingHours == 4)
    #expect(groups.oneOnOneHours == 1)
    #expect(groups.groupHours == 3)
    let mixed = try insights([
        slot("group", "09:00", "11:00", party("accepted", "sam@example.com", "kim@example.com")),
        slot("one", "10:00", "11:30", party("accepted", "lee@example.com")),
    ])
    #expect(mixed.oneOnOneHours == 1.5)
    #expect(mixed.groupHours == 1)
    #expect(mixed.meetingHours == 2.5)
}

@Test func focusTimeIsFocusEventsMinusMeetings() throws {
    let result = try insights([
        slot("focus", "09:00", "12:00", #""eventType":"focusTime""#),
        slot("meeting", "10:00", "11:00", party("accepted", "sam@example.com")),
        slot("more focus", "11:30", "12:30", #""eventType":"focusTime""#),
        slot("out of office", "16:00", "20:00", #""eventType":"outOfOffice""#),
    ])
    #expect(result.focusHours == 2.5)
    #expect(result.meetingHours == 1)
    #expect(result.colors.map(\.hours) == [1])
}

@Test func peopleLeaveOutDeclinedGuestsRoomsAndYourselfAndMatchIgnoringCase() throws {
    let result = try insights([
        slot("a", "09:00", "10:00", party("accepted", "Sam@Example.com", #"{"email":"kim@example.com","responseStatus":"declined"}"#, room)),
        slot("b", "09:30", "10:30", party("accepted", "sam@example.com", "lee@example.com")),
        slot("c", "13:00", "14:00", party("accepted", "SAM@example.com", #"{"email":"kim@example.com","responseStatus":"tentative"}"#)),
    ])
    #expect(result.people.map(\.name) == ["sam@example.com", "kim@example.com", "lee@example.com"])
    #expect(result.people.map(\.hours) == [2.5, 1, 1])
}

@Test func peopleShowTheTopFiveAndOnlyCountMeetingsWithFifteenOrFewerOtherPeople() throws {
    func crowd(_ count: Int) throws -> Insights {
        let guests = (1...count).map { #"{"email":"p\#($0)@example.com"}"# }
        return try insights([try slot("crowd", "09:00", "10:00", party("accepted", guests.joined(separator: ",")))])
    }
    #expect(try crowd(15).people.map(\.hours) == [1, 1, 1, 1, 1])
    let sixteen = try crowd(16)
    #expect(sixteen.groupHours == 1)
    #expect(sixteen.people.isEmpty)
}

@Test func colorHoursCountOnceOverOverlapsAndFallBackToTheCalendarColor() throws {
    let result = try insights([
        slot("a", "09:00", "10:00", #""colorId":"5","# + party("accepted", "sam@example.com")),
        slot("b", "09:30", "10:30", #""colorId":"5","# + party("accepted", "kim@example.com", "lee@example.com")),
        slot("c", "11:00", "12:00", party("accepted", "sam@example.com"), in: "home"),
        slot("d", "13:00", "14:30", party("accepted", "sam@example.com")),
    ])
    #expect(result.colors.map(\.name) == ["#111111", "#fbd75b", "#222222"])
    #expect(result.colors.map(\.hours) == [1.5, 1.5, 1])
}

@Test func hoursInsideTheWindowCountAndTheEightHourLimitUsesTheWholeEvent() throws {
    let result = try insights([
        booked("before", "2041-03-02 22:00", "2041-03-03 02:00", party("accepted", "sam@example.com")),
        booked("after", "2041-03-09 23:00", "2041-03-10 03:00", party("accepted", "sam@example.com")),
        booked("outside", "2041-03-11 09:00", "2041-03-11 10:00", party("accepted", "sam@example.com")),
        booked("long", "2041-03-02 20:00", "2041-03-03 05:00", party("accepted", "sam@example.com")),
    ])
    #expect(result.meetingHours == 3)
}

@Test func anUnknownEventColorOrCalendarFailsLoudly() throws {
    #expect(throws: HTTPError.self) { try insights([slot("a", "09:00", "10:00", #""colorId":"99","# + party("accepted", "sam@example.com"))]) }
    #expect(throws: HTTPError.self) { try insights([slot("b", "09:00", "10:00", party("accepted", "sam@example.com"), in: "someone@example.com")]) }
}
