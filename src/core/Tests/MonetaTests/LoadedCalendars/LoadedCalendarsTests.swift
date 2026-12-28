import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#9fe1e7","selected":true}"##)
private let home = try! decode(CalendarListEntry.self, ##"{"id":"home","summary":"Home","backgroundColor":"#f691b2"}"##)

private func read(_ json: String, in calendar: CalendarListEntry) throws -> Event? {
    EventCache.event(from: try Event.stored(decode([String: JSON].self, json)), in: calendar, colors: ["11": "#dc2127"])
}

private func item(_ json: String, in calendar: CalendarListEntry = work) throws -> Event {
    try #require(try read(json, in: calendar))
}

private func named(_ id: String, in calendar: CalendarListEntry = work) throws -> Event {
    try item(#"{"id":"\#(id)","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#, in: calendar)
}

@Test func aCalendarListReplacesTheCalendarsAndDropsTheMissingOnes() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home]))
    loaded.add(.events([try named("a"), try named("gone")], calendar: "work"))
    loaded.add(.events([try named("b", in: home)], calendar: "home"))
    loaded.add(.events([try named("a")], calendar: "work"))
    #expect(Set(loaded.events.map(\.id)) == ["a", "b"])
    loaded.add(.calendars([home]))
    #expect(loaded.calendars.map(\.name) == ["Home"])
    #expect(loaded.events.map(\.id) == ["b"])
}

@Test func anEventThatFailsToDecodeIsSkipped() throws {
    #expect(try read(#"{"id":"broken","start":{"date":"soon"}}"#, in: work) == nil)
}

@Test func aCalendarListOfOneAccountLeavesTheOtherAccountAlone() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home], account: "one"))
    loaded.add(.events([try named("mine")], calendar: "work", account: "one"))
    loaded.add(.calendars([work], account: "two"))
    loaded.add(.events([try named("shared")], calendar: "work", account: "two"))
    loaded.add(.calendars([], account: "one"))
    #expect(loaded.events.map(\.id) == ["shared"])
}

@Test func changesReplaceOnlyTheEventsTheyName() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work]))
    let exception = try item(#"{"id":"s_1","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-11 09:00"))}"#)
    loaded.add(.events([try named("a"), try named("b"), try named("s"), exception], calendar: "work"))
    loaded.add(.changes([try named("a"), try named("c")], deleted: ["s"], calendar: "work", account: nil))
    #expect(loaded.events.map(\.id).sorted() == ["a", "b", "c"])
}

@Test func theSameCalendarListChangesNothingAndANewColorRepaintsItsEvents() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work]))
    loaded.add(.events([try named("a"), try item(#"{"id":"own","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)], calendar: "work"))
    let repeated = loaded.add(.calendars([work]))
    #expect(!repeated)
    let repainted = loaded.add(.calendars([try decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#000000"}"##)]))
    #expect(repainted)
    #expect(loaded.events.compactMap(\.color) == ["#000000", "#dc2127"])
}

@Test func anEventTakesItsOwnColorOrElseItsCalendarColor() throws {
    #expect(try item(#"{"id":"a","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#).color == "#dc2127")
    #expect(try item(#"{"id":"b","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#).color == "#9fe1e7")
}

@Test func aCancelledInstanceKeepsItsOriginalDate() throws {
    let cancelled = try item(#"{"id":"s_1","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-11 09:00"))}"#)
    #expect(cancelled.status == "cancelled")
    #expect(cancelled.start.instant(in: .gmt) == at("2027-01-11 09:00", newYork))
}

@Test(arguments: ["Pacific/Kiritimati", "Asia/Tokyo", "Europe/London", "America/Los_Angeles", "Pacific/Pago_Pago"])
func anAllDayEventStaysOnItsDateInEveryZone(_ identifier: String) throws {
    let zone = try #require(TimeZone(identifier: identifier))
    let newYear = try named("newYear")
    let calendar = Calendar.gregorian(zone)
    let start = newYear.start.instant(in: zone)
    #expect(calendar.dateComponents([.year, .month, .day, .hour], from: start) == DateComponents(year: 2027, month: 1, day: 1, hour: 0))
    #expect(calendar.dateComponents([.day], from: start, to: newYear.end.instant(in: zone)).day == 1)
}

@Test func aNewCalendarColorReachesItsEventsButNotTheirOwnColors() throws {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([work, home]))
    let own = try item(#"{"id":"own","colorId":"11","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
    loaded.add(.events([try named("plain"), own], calendar: "work"))
    loaded.add(.events([try named("other", in: home)], calendar: "home"))
    loaded.replace(work.applying(CalendarEdit(color: "#16a765")))
    let colors = Dictionary(uniqueKeysWithValues: loaded.events.map { ($0.id, $0.color) })
    #expect(colors == ["plain": "#16a765", "own": "#dc2127", "other": "#f691b2"])
    #expect(loaded.calendars.map(\.backgroundColor) == ["#16a765", "#f691b2"])
}
