import Foundation
import Testing

@testable import Moneta

let newYork = TimeZone(identifier: "America/New_York")!
let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

func at(_ text: String, _ zone: TimeZone) -> Date {
    let parts = text.split(whereSeparator: { "- :T".contains($0) }).compactMap { Int($0) }
    let components = DateComponents(
        year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 4 ? parts[4] : 0)
    return Calendar.gregorian(zone).date(from: components)!
}

func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: Data(json.utf8))
}

func event(_ start: String, _ end: String) throws -> Event {
    try decode(Event.self, #"{"id":"x","start":\#(start),"end":\#(end)}"#)
}

func timed(_ text: String, _ zone: TimeZone = newYork) -> String {
    #"{"dateTime":"\#(at(text, zone).formatted(.iso8601))","timeZone":"\#(zone.identifier)"}"#
}

func plan(_ edit: EventEdit, current: Event? = nil, zone: TimeZone = newYork) throws -> [String: String] {
    let times = try edit.times(current: current, userZone: zone, defaultLength: 60)
    var plan: [String: String] = [:]
    for (name, time) in [("start", times.start), ("end", times.end)] {
        plan[name] = time.wire["date"]?.string ?? time.wire["dateTime"]?.string
    }
    return plan
}

@Test func aTimedEventBecomesAllDayAndKeepsItsDays() throws {
    var edit = EventEdit()
    edit.allDay = true
    let overnight = try event(timed("2027-05-01 22:00"), timed("2027-05-02 02:00"))
    #expect(try plan(edit, current: overnight) == ["start": "2027-05-01", "end": "2027-05-03"])
    let untilMidnight = try event(timed("2027-05-01 20:00"), timed("2027-05-02 00:00"))
    #expect(try plan(edit, current: untilMidnight) == ["start": "2027-05-01", "end": "2027-05-02"])
    let empty = try event(timed("2027-05-01 20:00"), timed("2027-05-01 20:00"))
    #expect(try plan(edit, current: empty) == ["start": "2027-05-01", "end": "2027-05-02"])
}

@Test func anAllDayEventBecomesTimedWithTheDefaultOrGivenLength() throws {
    let current = try event(#"{"date":"2027-07-04"}"#, #"{"date":"2027-07-05"}"#)
    var edit = EventEdit()
    edit.allDay = false
    edit.start = at("2027-07-04 10:00", newYork)
    #expect(try plan(edit, current: current)["end"] == at("2027-07-04 11:00", newYork).formatted(.iso8601))
    edit.length = 30
    #expect(try plan(edit, current: current)["end"] == at("2027-07-04 10:30", newYork).formatted(.iso8601))
}

@Test func aTimeEditKeepsAStoredUTCEnd() throws {
    let current = try event(timed("2027-05-01 09:00"), #"{"dateTime":"2027-05-01T14:00:00Z","timeZone":"UTC"}"#)
    var edit = EventEdit()
    edit.start = at("2027-05-02 09:00", newYork)
    let times = try edit.times(current: current, userZone: newYork, defaultLength: 60)
    #expect(times.end.wire["timeZone"]?.string.flatMap { TimeZone(identifier: $0) } == TimeZone(identifier: "UTC"))
    #expect(times.end.wire["dateTime"]?.string == "2027-05-02T14:00:00Z")
}

@Test func searchFiltersMatchLikeGoogleIgnoringCaseAndAccents() throws {
    let event = try decode(
        Event.self,
        #"{"id":"a","start":\#(timed("2041-03-04 09:00")),"end":\#(timed("2041-03-04 10:00")),"summary":"Résumé review","description":"Weekly STANDUP notes","location":"Room 4, Café Uno","organizer":{"email":"boss@example.com","displayName":"Dana Boss"},"attendees":[{"email":"sam@example.com","displayName":"Sam Lee"}]}"#)
    let bare = try decode(Event.self, #"{"id":"b","start":\#(timed("2041-03-04 09:00")),"end":\#(timed("2041-03-04 10:00"))}"#)
    for who in ["SAM@example", "lee", "boss@", "dana b"] { #expect(event.matches(who: who), "\(who)") }
    #expect(!event.matches(who: "alex"))
    #expect(!bare.matches(who: "sam"))
    #expect(event.matches(place: "cafe"))
    #expect(!event.matches(place: "room 5"))
    for text in ["resume", "standup", "café"] { #expect(!event.matches(without: text), "\(text)") }
    #expect(event.matches(without: "lunch"))
    #expect(!event.matches(who: "sam", place: "hall"))
    #expect(bare.matches(who: "", place: "", without: ""))
}
