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
    let times = try times(of: edit, current: current, userZone: zone, defaultLength: 60)
    var plan: [String: String] = [:]
    for (name, time) in [("start", times.start), ("end", times.end)] {
        plan[name] = time["date"]?.string ?? time["dateTime"]?.string
    }
    return plan
}

@Test func movingAcrossTheDSTChangeKeepsTheLength() throws {
    let current = try event(timed("2027-03-13 22:00"), timed("2027-03-14 04:00"))
    var edit = EventEdit()
    edit.start = at("2027-03-20 22:00", newYork)
    let moved = try plan(edit, current: current)
    #expect(moved["start"] == at("2027-03-20 22:00", newYork).formatted(.iso8601))
    #expect(moved["end"] == at("2027-03-20 22:00", newYork).addingTimeInterval(5 * 3600).formatted(.iso8601))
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

@Test func movingAnAllDayEventKeepsItsDays() throws {
    let current = try event(#"{"date":"2027-07-10"}"#, #"{"date":"2027-07-13"}"#)
    var edit = EventEdit()
    edit.start = at("2027-11-05", newYork)
    #expect(try plan(edit, current: current) == ["start": "2027-11-05", "end": "2027-11-08"])
}

@Test func anAllDayDateDoesNotShiftWithTheZone() throws {
    var edit = EventEdit()
    edit.allDay = true
    edit.startZone = TimeZone(identifier: "Asia/Tokyo")
    edit.start = at("2027-07-04", edit.startZone!)
    #expect(try plan(edit, zone: losAngeles) == ["start": "2027-07-04", "end": "2027-07-05"])
}

@Test func keepEndChangesOnlyTheStart() throws {
    let current = try event(timed("2027-06-01 09:00"), timed("2027-06-01 10:00"))
    var edit = EventEdit()
    edit.start = at("2027-06-01 08:00", newYork)
    edit.keepEnd = true
    #expect(try plan(edit, current: current)["end"] == at("2027-06-01 10:00", newYork).formatted(.iso8601))
}

@Test func theStartAndEndZonesStaySeparate() throws {
    var edit = EventEdit()
    edit.start = at("2027-06-10 22:00", losAngeles)
    edit.end = at("2027-06-11 16:00", TimeZone(identifier: "Europe/London")!)
    edit.startZone = losAngeles
    edit.endZone = TimeZone(identifier: "Europe/London")
    let times = try times(of: edit, current: nil, userZone: newYork, defaultLength: 60)
    #expect(times.start["timeZone"]?.string == "America/Los_Angeles")
    #expect(times.end["timeZone"]?.string == "Europe/London")
}

@Test func aRepeatedClockTimeKeepsItsRealLengthByLeavingTheZone() throws {
    let la = losAngeles
    let first = at("2030-11-03 01:30", la)
    var edit = EventEdit()
    edit.start = first
    let sent = try times(of: edit, current: nil, userZone: la, defaultLength: 60)
    #expect(sent.start["timeZone"]?.string == "America/Los_Angeles")
    #expect(sent.end["timeZone"]?.string == "UTC")
    #expect(sent.end["dateTime"]?.string == (first + 3600).formatted(.iso8601))
    edit.start = at("2030-11-03 03:30", la)
    #expect(try times(of: edit, current: nil, userZone: la, defaultLength: 60).end["timeZone"]?.string == "America/Los_Angeles")
}
