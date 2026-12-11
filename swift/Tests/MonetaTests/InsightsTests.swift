import Foundation
import Testing

@testable import Moneta

func booked(_ id: String, _ start: String, _ end: String, _ fields: String = "", in calendar: String = "work") throws -> Event {
    try decode(Event.self, #"{"id":"\#(id)","calendar":"\#(calendar)","start":\#(timed(start)),"end":\#(timed(end))\#(fields.isEmpty ? "" : "," + fields)}"#)
}

let week = (from: at("2041-03-03", newYork), to: at("2041-03-10", newYork))

func insights(_ events: [Event]) throws -> Insights {
    let entries = try decode(
        [CalendarListEntry].self,
        ##"[{"id":"work","summary":"Work","backgroundColor":"#111111"},{"id":"home","summary":"Home","summaryOverride":"Family","backgroundColor":"#222222"}]"##)
    let palette = try decode(Palette.self, ##"{"calendar":{},"event":{"5":{"background":"#fbd75b","foreground":"#1d1d1d"}}}"##)
    return Insights(events: events, from: week.from, to: week.to, calendars: entries, palette: palette)
}

func shares(_ list: [Insights.Share]) -> [String: Double] {
    Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0.hours) })
}

func party(_ me: String?, _ others: String...) -> String {
    func guest(_ spec: String) -> String {
        if spec.hasPrefix("{") { return spec }
        let parts = spec.split(separator: ":")
        return parts.count == 2 ? #"{"email":"\#(parts[0])","responseStatus":"\#(parts[1])"}"# : #"{"email":"\#(spec)"}"#
    }
    var list = others.map(guest)
    guard let me else { return #""organizer":{"email":"me@example.com","self":true},"attendees":[\#(list.joined(separator: ","))]"# }
    list.insert(#"{"email":"me@example.com","self":true,"responseStatus":"\#(me)"}"#, at: 0)
    return #""attendees":[\#(list.joined(separator: ","))]"#
}

let room = #"{"email":"room@resource.calendar.google.com","resource":true}"#

func slot(_ id: String, _ start: String, _ end: String, _ fields: String = "", in calendar: String = "work") throws -> Event {
    try booked(id, "2041-03-04 \(start)", "2041-03-04 \(end)", fields, in: calendar)
}

func minutes(_ hours: Double) -> Int { Int((hours * 60).rounded()) }

@Test func whoMatchesGuestAndOrganizerByEmailOrNameIgnoringCase() throws {
    let event = try booked(
        "a", "2041-03-04 09:00", "2041-03-04 10:00",
        #""organizer":{"email":"boss@example.com","displayName":"Dana Boss"},"attendees":[{"email":"sam@example.com","displayName":"Sam Lee"}]"#)
    for text in ["SAM@example", "lee", "boss@", "dana b"] {
        #expect(EventFilter(who: text).matches(event), "\(text)")
    }
    #expect(!EventFilter(who: "alex").matches(event))
    #expect(!EventFilter(who: "sam").matches(try booked("b", "2041-03-04 09:00", "2041-03-04 10:00")))
}

@Test func whereMatchesTheLocationIgnoringCase() throws {
    let room = try booked("a", "2041-03-04 09:00", "2041-03-04 10:00", #""location":"Room 4, Café Ünïcode""#)
    #expect(EventFilter(place: "room 4").matches(room))
    #expect(EventFilter(place: "CAFÉ").matches(room))
    #expect(!EventFilter(place: "room 5").matches(room))
    #expect(!EventFilter(place: "room").matches(try booked("b", "2041-03-04 09:00", "2041-03-04 10:00")))
}

@Test func withoutDropsEventsWhoseTitleDescriptionOrLocationContainTheText() throws {
    let title = try booked("t", "2041-03-04 09:00", "2041-03-04 10:00", #""summary":"Standup""#)
    let note = try booked("d", "2041-03-04 09:00", "2041-03-04 10:00", #""description":"Weekly STANDUP notes""#)
    let place = try booked("l", "2041-03-04 09:00", "2041-03-04 10:00", #""location":"standup room""#)
    let other = try booked("o", "2041-03-04 09:00", "2041-03-04 10:00", #""summary":"Lunch""#)
    let filter = EventFilter(without: "standup")
    #expect([title, note, place, other].filter(filter.matches).map(\.id) == ["o"])
    #expect(filter.matches(try booked("n", "2041-03-04 09:00", "2041-03-04 10:00")))
}

@Test func filtersTogetherNeedEveryOneToPass() throws {
    let event = try booked("a", "2041-03-04 09:00", "2041-03-04 10:00", #""summary":"Sync","location":"Room 4","# + party("accepted", "sam@example.com"))
    #expect(EventFilter(who: "sam", place: "room", without: "lunch").matches(event))
    #expect(!EventFilter(who: "sam", place: "room", without: "sync").matches(event))
    #expect(!EventFilter(who: "sam", place: "hall").matches(event))
    #expect(EventFilter().matches(event))
}

@Test func emptyFiltersMatchEveryEvent() throws {
    let bare = try booked("a", "2041-03-04 09:00", "2041-03-04 10:00")
    let full = try booked("b", "2041-03-04 09:00", "2041-03-04 10:00", #""summary":"Sync","location":"Room 4","# + party("accepted", "sam@example.com"))
    for event in [bare, full] {
        #expect(EventFilter(who: "", place: "", without: "").matches(event), "\(event.id)")
        #expect(EventFilter(who: "").matches(event), "\(event.id)")
        #expect(EventFilter(place: "").matches(event), "\(event.id)")
        #expect(EventFilter(without: "").matches(event), "\(event.id)")
    }
}

@Test func filtersIgnoreAccentsLikeGoogleSearch() throws {
    let cafe = try booked("c", "2041-03-04 09:00", "2041-03-04 10:00", #""summary":"Résumé review","location":"Café Uno","#)
    #expect(EventFilter(place: "cafe").matches(cafe))
    #expect(!EventFilter(without: "resume").matches(cafe))
}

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
        slot("cancelled", "09:00", "10:00", #""status":"cancelled","# + party("accepted", "sam@example.com")),
        slot("eight hours", "09:00", "17:00", party("accepted", "sam@example.com")),
        slot("longer", "09:00", "20:00", party("accepted", "sam@example.com")),
        decode(Event.self, #"{"id":"day","calendar":"work","start":{"date":"2041-03-04"},"end":{"date":"2041-03-05"},"# + party("accepted", "sam@example.com") + "}"),
    ]
    for event in ignored {
        let result = try insights([event])
        #expect(result.meetingHours == 0 && result.needResponseHours == 0, "\(event.id)")
    }
    let almost = try insights([slot("almost", "09:00", "16:59", party("accepted", "sam@example.com"))])
    #expect(minutes(almost.meetingHours) == 7 * 60 + 59)
}

@Test func needToRespondHoldsUnansweredMeetingsButNotMaybe() throws {
    let result = try insights([
        slot("none", "09:00", "10:00", party("needsAction", "sam@example.com")),
        slot("blank", "11:00", "12:30", #""attendees":[{"email":"me@example.com","self":true},{"email":"sam@example.com"}]"#),
        slot("maybe", "13:00", "14:00", party("tentative", "sam@example.com")),
        slot("yes", "15:00", "16:00", party("accepted", "sam@example.com")),
        slot("alone", "17:00", "18:00", party("needsAction")),
        slot("eight hours", "00:00", "08:00", party("needsAction", "sam@example.com")),
        slot("overlap", "09:30", "10:30", party("needsAction", "kim@example.com")),
    ])
    #expect(result.needResponseHours == 3)
    #expect(result.meetingHours == 1)
    #expect(result.people.map(\.name) == ["sam@example.com"])
}

@Test func oneOnOneIsOneOtherGuestAndGroupIsTwoOrMore() throws {
    let result = try insights([
        slot("one", "09:00", "10:00", party("accepted", "sam@example.com")),
        slot("two", "11:00", "13:00", party("accepted", "sam@example.com", "kim@example.com")),
        slot("room", "14:00", "15:00", party("accepted", "sam@example.com", room)),
    ])
    #expect(result.oneOnOneHours == 2)
    #expect(result.groupHours == 2)
    #expect(result.meetingHours == 4)
}

@Test func timeInMeetingsCountsOnceWhenMeetingsOverlap() throws {
    let groups = try insights([
        slot("a", "09:00", "11:00", party("accepted", "sam@example.com", "kim@example.com")),
        slot("b", "10:00", "12:00", party("accepted", "sam@example.com", "lee@example.com")),
        slot("c", "09:30", "10:30", party("accepted", "ann@example.com", "bob@example.com")),
    ])
    #expect(groups.meetingHours == 3)
    #expect(groups.groupHours == 3)
    let ones = try insights([
        slot("a", "09:00", "10:00", party("accepted", "sam@example.com")),
        slot("b", "09:30", "10:30", party("accepted", "kim@example.com")),
        slot("c", "09:00", "10:30", party("accepted", "lee@example.com")),
    ])
    #expect(ones.oneOnOneHours == 1.5)
    #expect(ones.meetingHours == 1.5)
}

@Test func oneOnOneTimeWinsOverGroupTimeAtTheSameTime() throws {
    let part = try insights([
        slot("group", "09:00", "11:00", party("accepted", "sam@example.com", "kim@example.com")),
        slot("one", "10:00", "11:30", party("accepted", "lee@example.com")),
    ])
    #expect(part.oneOnOneHours == 1.5)
    #expect(part.groupHours == 1)
    #expect(part.meetingHours == 2.5)
    let inside = try insights([
        slot("one", "09:00", "12:00", party("accepted", "lee@example.com")),
        slot("group", "10:00", "11:00", party("accepted", "sam@example.com", "kim@example.com")),
    ])
    #expect(inside.oneOnOneHours == 3)
    #expect(inside.groupHours == 0)
    #expect(inside.meetingHours == 3)
}

@Test func focusTimeIsFocusEventsMinusMeetings() throws {
    let result = try insights([
        slot("focus", "09:00", "12:00", #""eventType":"focusTime""#),
        slot("meeting", "10:00", "11:00", party("accepted", "sam@example.com")),
        slot("more focus", "11:30", "12:30", #""eventType":"focusTime""#),
        slot("declined focus", "14:00", "15:00", #""eventType":"focusTime","# + party("declined")),
        slot("free focus", "15:00", "16:00", #""eventType":"focusTime","transparency":"transparent""#),
        slot("out of office", "16:00", "20:00", #""eventType":"outOfOffice""#),
    ])
    #expect(result.focusHours == 2.5)
    #expect(result.meetingHours == 1)
    #expect(result.needResponseHours == 0)
    #expect(result.colors.map(\.hours) == [1])
}

@Test func focusTimeWithNoMeetingsKeepsItsFullLength() throws {
    let result = try insights([slot("focus", "09:00", "11:30", #""eventType":"focusTime""#)])
    #expect(result.focusHours == 2.5)
    #expect(result.meetingHours == 0)
}

@Test func peopleLeaveOutGuestsWhoDeclinedRoomsAndYourself() throws {
    let result = try insights([
        slot("a", "09:00", "10:00", party("accepted", "sam@example.com", "kim@example.com:declined", room)),
        slot("b", "11:00", "12:00", party("accepted", "lee@example.com:accepted", "kim@example.com:tentative")),
    ])
    #expect(shares(result.people) == ["sam@example.com": 1, "lee@example.com": 1, "kim@example.com": 1])
    #expect(result.groupHours == 2)
    #expect(result.oneOnOneHours == 0)
}

@Test func peopleOnlyCountMeetingsWithFifteenOrFewerOtherPeople() throws {
    func crowd(_ count: Int) throws -> Insights {
        let emails = (1...count).map { "p\($0)@example.com" }
        return try insights([try slot("crowd", "09:00", "10:00", #""attendees":[{"email":"me@example.com","self":true,"responseStatus":"accepted"},"# + emails.map { #"{"email":"\#($0)"}"# }.joined(separator: ",") + "]")])
    }
    let fifteen = try crowd(15)
    #expect(fifteen.meetingHours == 1)
    #expect(fifteen.people.count == 5)
    #expect(fifteen.people.map(\.hours) == [1, 1, 1, 1, 1])
    let sixteen = try crowd(16)
    #expect(sixteen.meetingHours == 1)
    #expect(sixteen.groupHours == 1)
    #expect(sixteen.people.isEmpty)
}

@Test func peopleRankTheTopFiveByHoursAndSkipMeetingsYouHaveNotAccepted() throws {
    var events: [Event] = []
    for (index, name) in ["a", "b", "c", "d", "e", "f"].enumerated() {
        events.append(try booked(name, "2041-03-0\(4 + index) 08:00", "2041-03-0\(4 + index) \(9 + index):00", party("accepted", "\(name)@example.com")))
    }
    events.append(try slot("pending", "20:00", "23:00", party("needsAction", "z@example.com")))
    events.append(try slot("maybe", "20:00", "23:00", party("tentative", "y@example.com")))
    let result = try insights(events)
    #expect(result.people.map(\.name) == ["f@example.com", "e@example.com", "d@example.com", "c@example.com", "b@example.com"])
    #expect(result.people.map(\.hours) == [6, 5, 4, 3, 2])
}

@Test func aPersonCountsOnceOverOverlapsAndAddressesMatchIgnoringCase() throws {
    let result = try insights([
        slot("one", "09:00", "10:00", party("accepted", "Sam@Example.com")),
        slot("two", "09:30", "10:30", party("accepted", "sam@example.com", "kim@example.com")),
        slot("three", "13:00", "14:00", party("accepted", "SAM@example.com")),
    ])
    #expect(result.people.map(\.name) == ["sam@example.com", "kim@example.com"])
    #expect(result.people.map(\.hours) == [2.5, 1])
}

@Test func colorHoursCountOnceOverOverlapsAndFallBackToTheCalendarColor() throws {
    let result = try insights([
        slot("a", "09:00", "10:00", #""colorId":"5","# + party("accepted", "sam@example.com")),
        slot("b", "09:30", "10:30", #""colorId":"5","# + party("accepted", "kim@example.com", "lee@example.com")),
        slot("c", "11:00", "12:00", party("accepted", "sam@example.com"), in: "home"),
        slot("d", "13:00", "14:30", party("accepted", "sam@example.com")),
        slot("alone", "15:00", "16:00", #""colorId":"5""#),
    ])
    #expect(shares(result.colors) == ["#fbd75b": 1.5, "#222222": 1, "#111111": 1.5])
    #expect(result.colors.first?.hours == 1.5)
    #expect(result.colors.last?.name == "#222222")
}

@Test func hoursInsideTheWindowCountAndTheEightHourLimitUsesTheWholeEvent() throws {
    let result = try insights([
        booked("before", "2041-03-02 22:00", "2041-03-03 02:00", party("accepted", "sam@example.com")),
        booked("after", "2041-03-09 23:00", "2041-03-10 03:00", party("accepted", "sam@example.com")),
        booked("outside", "2041-03-11 09:00", "2041-03-11 10:00", party("accepted", "sam@example.com")),
        booked("long", "2041-03-02 20:00", "2041-03-03 05:00", party("accepted", "sam@example.com")),
        booked("multi day", "2041-03-01 00:00", "2041-03-20 00:00", party("accepted", "sam@example.com")),
    ])
    #expect(result.meetingHours == 3)
    #expect(result.oneOnOneHours == 3)
}
