import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#9fe1e7","selected":true}"##)
private let palette = ["11": try! decode(Palette.Swatch.self, ##"{"background":"#dc2127","foreground":"#1d1d1d"}"##)]

private func item(_ json: String) throws -> Event {
    try #require(Events.parsed(try decode([String: JSON].self, json), in: work, colors: palette))
}

private func named(_ id: String) throws -> Event {
    try item(#"{"id":"\#(id)","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
}

@Test func anEventThatFailsToDecodeIsSkipped() throws {
    #expect(Events.parsed(try decode([String: JSON].self, #"{"id":"broken","start":{"date":"soon"}}"#), in: work, colors: palette) == nil)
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
