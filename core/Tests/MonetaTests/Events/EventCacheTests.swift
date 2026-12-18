import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#9fe1e7"}"##)
private let home = try! decode(CalendarListEntry.self, ##"{"id":"home","summary":"Home","backgroundColor":"#f691b2"}"##)

private func item(_ json: String) throws -> [String: JSON] {
    try decode([String: JSON].self, json)
}

private func titled(_ id: String, _ title: String = "", series: String? = nil) throws -> [String: JSON] {
    let link = series.map { #""recurringEventId":"\#($0)","originalStartTime":\#(timed("2027-01-11 09:00")),"# } ?? ""
    return try item(#"{"id":"\#(id)","summary":"\#(title)",\#(link)"start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
}

private func weekly(_ id: String) throws -> [String: JSON] {
    try item(#"{"id":"\#(id)","recurrence":["RRULE:FREQ=WEEKLY"],"start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 10:00"))}"#)
}

struct EventCacheTests {
    let cache: EventCache

    init() async throws {
        cache = try EventCache()
        try await cache.keep([work, home])
    }

    @discardableResult func save(_ items: [[String: JSON]], in entry: CalendarListEntry = work, token: String? = "t", replacing: Bool = false)
        async throws -> [Event]
    {
        try await cache.save(items, in: entry, colors: [:], token: token, replacing: replacing)
    }

    @Test func aChangedEventReplacesItsRowAndKeepsTheOthers() async throws {
        try await save([titled("a", "Old"), titled("b")], token: "t1", replacing: true)
        let saved = try await save([titled("a", "New")], token: "t2")
        #expect(Set(saved.map(\.summary)) == ["", "New"])
        #expect(try await cache.token(of: "work") == "t2")
        let loaded = try await cache.read()
        #expect(loaded.calendars.map(\.id) == ["work", "home"])
        #expect(loaded.events.first { $0.id == "a" }?.color == "#9fe1e7")
        #expect(loaded.events.first { $0.id == "a" }?.calendar == "work")
    }

    @Test func aCancelledEventDeletesItsRow() async throws {
        try await save([titled("a"), titled("b")], replacing: true)
        let saved = try await save([item(#"{"id":"a","status":"cancelled"}"#)])
        #expect(saved.map(\.id) == ["b"])
    }

    @Test func aCancelledSeriesDeletesItsExceptions() async throws {
        try await save([weekly("s"), titled("s_1", "Moved", series: "s"), titled("b")], replacing: true)
        let exception = try item(#"{"id":"s_2","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-18 09:00"))}"#)
        let saved = try await save([item(#"{"id":"s","status":"cancelled"}"#), exception])
        #expect(saved.map(\.id) == ["b"])
    }

    @Test func aCancelledExceptionIsKeptAndSkipsItsDate() async throws {
        try await save([weekly("s")], replacing: true)
        let cancelled = try item(#"{"id":"s_1","status":"cancelled","recurringEventId":"s","originalStartTime":\#(timed("2027-01-11 09:00"))}"#)
        let saved = try await save([cancelled])
        #expect(Set(saved.map(\.id)) == ["s", "s_1"])
        let occurrences = Occurrences(try await cache.read().events, zone: newYork)
        let days = occurrences.occurrences(in: DateInterval(start: at("2027-01-01 00:00", newYork), end: at("2027-01-20 00:00", newYork)))
        #expect(days.map(\.start) == [at("2027-01-04 09:00", newYork), at("2027-01-18 09:00", newYork)])
    }

    @Test func aFullListReplacesEveryRowOfItsCalendarOnly() async throws {
        try await save([titled("old")], token: "t1", replacing: true)
        try await save([titled("h")], in: home, replacing: true)
        let saved = try await save([titled("fresh")], token: "t2", replacing: true)
        #expect(saved.map(\.id) == ["fresh"])
        #expect(Set(try await cache.read().events.map(\.id)) == ["fresh", "h"])
        #expect(try await cache.token(of: "work") == "t2")
    }

    @Test func aCalendarDroppedFromTheListLosesItsRows() async throws {
        try await save([titled("a")], token: "t1", replacing: true)
        try await save([titled("h")], in: home, token: "h1", replacing: true)
        try await cache.keep([home])
        let loaded = try await cache.read()
        #expect(loaded.calendars.map(\.id) == ["home"])
        #expect(loaded.events.map(\.id) == ["h"])
        #expect(try await cache.token(of: "home") == "h1")
    }

    @Test func aChangedEventThatFailsToDecodeLosesItsRow() async throws {
        try await save([titled("a"), titled("b")], replacing: true)
        let saved = try await save([item(#"{"id":"a","start":{"date":"soon"}}"#)])
        #expect(saved.map(\.id) == ["b"])
    }

    @Test func aNewCalendarColorShowsOnTheCachedEvents() async throws {
        try await save([titled("a")], replacing: true)
        try await cache.keep([try decode(CalendarListEntry.self, ##"{"id":"work","summary":"Work","backgroundColor":"#000000"}"##), home])
        #expect(try await cache.read().events.map(\.color) == ["#000000"])
        #expect(try await cache.token(of: "work") == "t")
    }

    @Test func clearingEmptiesTheCache() async throws {
        try await save([titled("a")], replacing: true)
        try cache.clear()
        let loaded = try await cache.read()
        #expect(loaded.calendars.isEmpty)
        #expect(loaded.events.isEmpty)
    }
}
