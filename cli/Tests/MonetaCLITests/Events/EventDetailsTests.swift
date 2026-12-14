import ArgumentParser
import Foundation
import Moneta
import Testing

@testable import MonetaCLI

private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
private let newYork = TimeZone(identifier: "America/New_York")!

private func at(_ text: String, _ zone: TimeZone) -> Date {
    let parts = text.split(whereSeparator: { "- :T".contains($0) }).compactMap { Int($0) }
    let components = DateComponents(
        year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 4 ? parts[4] : 0)
    return Calendar.gregorian(zone).date(from: components)!
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: Data(json.utf8))
}

func repeatEdit(_ arguments: [String], starting day: String) async throws -> EventEdit {
    var edit = EventEdit()
    try await RepeatFields.parse(arguments).apply(to: &edit, start: at(day + " 09:00", losAngeles), in: losAngeles)
    return edit
}

@Test(arguments: [("2026-12-28", "MO"), ("2026-12-25", "FR"), ("2027-02-22", "MO"), ("2028-02-29", "TU")])
func lastWeekdayRepeatsOnADateInTheLastSevenDaysOfItsMonth(day: String, code: String) async throws {
    #expect(try await repeatEdit(["--repeat", "monthly-last-weekday"], starting: day).recurrence == ["RRULE:FREQ=MONTHLY;BYDAY=-1" + code])
}

@Test(arguments: ["2026-12-24", "2026-12-14", "2027-02-21", "2028-02-22"])
func lastWeekdayRefusesADateBeforeTheLastSevenDaysOfItsMonth(day: String) async throws {
    let error = try await #require(throws: ValidationError.self) { try await repeatEdit(["--repeat", "monthly-last-weekday"], starting: day) }
    #expect(error.message.contains("last 7 days"))
}

@Test(arguments: ["2031-03-10", "2031-03-10 5pm", "2031-03-10 11:59pm"])
func untilWithOrWithoutATimeEndsTheSeriesOnThatDay(until: String) async throws {
    #expect(try await repeatEdit(["--until", until], starting: "2031-03-03").until == at("2031-03-11", losAngeles))
}

@Test func onTrimsAndUppercasesEachDay() async throws {
    #expect(try await repeatEdit(["--on", "mo, We ,-1fr,+2SU"], starting: "2031-03-03").days == ["MO", "WE", "-1FR", "+2SU"])
}

@Test(arguments: [("monday", "monday"), ("MO,XX", "XX"), ("MO, 0TU", "0TU"), ("54MO", "54MO"), ("1.5MO", "1.5MO")])
func onRefusesAnEntryThatIsNotADayCode(text: String, bad: String) async throws {
    let error = try await #require(throws: ValidationError.self) { try await repeatEdit(["--on", text], starting: "2031-03-03") }
    #expect(error.message.contains("\"\(bad)\""))
}

@Test func aDeletedInstanceListsItsSeriesIdSoTheWholeSeriesCanBeRestored() throws {
    let instance = try decode(
        Event.self,
        #"{"id":"s_20320914T160000Z","status":"cancelled","summary":"Plan","recurringEventId":"s","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(instance.line(in: newYork).hasSuffix("Plan (cancelled series s)"))
    let single = try decode(Event.self, #"{"id":"x","status":"cancelled","summary":"Plan","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(single.line(in: newYork).hasSuffix("Plan (cancelled)"))
}
