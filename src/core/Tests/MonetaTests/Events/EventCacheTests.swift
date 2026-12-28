import Foundation
import GRDB
import Testing

@testable import Moneta

private func calendar(_ id: String, color: String = "#111111") throws -> CalendarListEntry {
    try decode(CalendarListEntry.self, ##"{"id":"\##(id)","summary":"\##(id)","backgroundColor":"\##(color)"}"##)
}

private func item(_ json: String) throws -> [String: JSON] {
    try decode([String: JSON].self, json)
}

private func titled(_ id: String, _ title: String = "") throws -> [String: JSON] {
    try item(#"{"id":"\#(id)","summary":"\#(title)","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
}

private func weekly(_ id: String) throws -> [String: JSON] {
    try item(#"{"id":"\#(id)","recurrence":["RRULE:FREQ=WEEKLY"],"start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 10:00"))}"#)
}

private func cancelled(_ id: String, of series: String, on day: String) throws -> [String: JSON] {
    try item(#"{"id":"\#(id)","status":"cancelled","recurringEventId":"\#(series)","originalStartTime":\#(timed(day))}"#)
}

struct EventCacheTests {
    let cache = EventCache(LocalDatabase())
    let work: CalendarListEntry
    let home: CalendarListEntry

    init() async throws {
        let kept = try await cache.keep([calendar("work"), calendar("home")], account: "one")
        (work, home) = (kept[0], kept[1])
    }

    @discardableResult func save(_ items: [[String: JSON]], in entry: CalendarListEntry? = nil, syncToken: String = "t", replacing: Bool = false) async throws -> LoadedCalendars {
        var loaded = try await cache.read()
        if let arrival = try await cache.save(items, in: entry ?? work, syncToken: syncToken, replacing: replacing) { loaded.add(arrival) }
        let saved = try await cache.read()
        #expect(saved.events.map(\.id).sorted() == loaded.events.map(\.id).sorted())
        return saved
    }

    @Test func aChangedEventReplacesItsRowAndKeepsTheOthers() async throws {
        try await save([titled("a", "Old"), titled("b")], syncToken: "t1", replacing: true)
        let saved = try await save([titled("a", "New")], syncToken: "t2")
        #expect(saved.events.map(\.summary).sorted { ($0 ?? "") < ($1 ?? "") } == ["", "New"])
        let changed = try #require(saved.events.first { $0.id == "a" })
        #expect(changed.calendar == "work" && changed.account == "one" && changed.color == "#111111")
        #expect(try await cache.syncToken(of: work) == "t2")
    }

    @Test func aDeletedSeriesTakesItsExceptionsInAnyOrder() async throws {
        try await save([weekly("s"), cancelled("s_1", of: "s", on: "2027-01-11 09:00"), titled("b")], replacing: true)
        let saved = try await save([item(#"{"id":"s","status":"cancelled"}"#), cancelled("s_2", of: "s", on: "2027-01-18 09:00")])
        #expect(saved.events.map(\.id) == ["b"])
    }

    @Test func aCancelledOccurrenceIsKeptAndSkipsItsDate() async throws {
        try await save([weekly("s")], replacing: true)
        let saved = try await save([cancelled("s_1", of: "s", on: "2027-01-11 09:00")])
        let days = Occurrences(saved.events, zone: newYork).occurrences(in: DateInterval(start: at("2027-01-01", newYork), end: at("2027-01-20", newYork)))
        #expect(days.map(\.start) == [at("2027-01-04 09:00", newYork), at("2027-01-18 09:00", newYork)])
    }

    @Test func aFullListReplacesItsCalendarOnly() async throws {
        try await save([titled("old")], replacing: true)
        try await save([titled("h")], in: home, replacing: true)
        let saved = try await save([titled("fresh")], replacing: true)
        #expect(Set(saved.events.map(\.id)) == ["fresh", "h"])
    }

    @Test func eachAccountKeepsItsOwnCalendars() async throws {
        let shared = try await cache.keep([calendar("work", color: "#222222")], account: "two")[0]
        try await save([titled("a", "One")], replacing: true)
        try await save([titled("a", "Two")], in: shared, replacing: true)
        #expect(try await cache.read().events.compactMap(\.color).sorted() == ["#111111", "#222222"])
        _ = try await cache.keep([], account: "one")
        #expect(try await cache.read().events.map(\.account) == ["two"])
        try await cache.forget(account: "two")
        #expect(try await cache.read().calendars.isEmpty)
    }

    @Test func aFieldTheAppDoesNotReadYetIsStored() async throws {
        let database = LocalDatabase()
        let cache = EventCache(database)
        let entry = try await cache.keep([calendar("work")], account: "one")[0]
        var raw = try titled("a")
        raw["somethingNew"] = .string("kept")
        _ = try await cache.save([raw], in: entry, syncToken: nil, replacing: true)
        let data = try await database.queue.read { try Data.fetchOne($0, sql: "SELECT data FROM event") }
        #expect(try JSONDecoder().decode([String: JSON].self, from: #require(data))["somethingNew"]?.string == "kept")
    }

    @Test func anEventThatNoLongerDecodesDisappearsAndTheOthersStay() async throws {
        try await save([titled("a"), titled("b")], replacing: true)
        #expect(try await save([item(#"{"id":"a","start":{"date":"soon"}}"#)]).events.map(\.id) == ["b"])
    }

    @Test func aLocalChangeIsStoredWithItsTimes() async throws {
        let loaded = try await save([weekly("s"), titled("a")], replacing: true)
        var edit = EventEdit()
        edit.id = "new"
        edit.title = "Planning"
        edit.start = at("2027-01-05 10:00", newYork)
        edit.end = at("2027-01-05 11:15", newYork)
        try await cache.apply(loaded.creating(edit, in: "work", zone: newYork))
        try await cache.apply(loaded.deleting(#require(loaded.events.first { $0.id == "a" }), scope: .this, zone: newYork))
        let saved = try await cache.read()
        #expect(saved.events.map(\.id).sorted() == ["new", "s"])
        let made = try #require(saved.events.first { $0.id == "new" })
        #expect(made.start.instant(in: newYork) == edit.start && made.end.instant(in: newYork) == edit.end)
        #expect(made.start.zone == newYork && made.color == "#111111")
    }

    @Test func clearingRemovesEverything() async throws {
        try await save([titled("a")], replacing: true)
        try cache.clear()
        let saved = try await cache.read()
        #expect(saved.calendars.isEmpty && saved.events.isEmpty)
    }
}

struct LocalDatabaseTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)")
    var file: URL { folder.appending(path: "moneta.sqlite") }

    @Test func eventsAreThereAfterReopening() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let entry = try await EventCache(LocalDatabase(at: file)).keep([calendar("work")], account: "one")[0]
        _ = try await EventCache(LocalDatabase(at: file)).save([titled("a")], in: entry, syncToken: "t", replacing: true)
        let reopened = EventCache(LocalDatabase(at: file))
        #expect(try await reopened.read().events.map(\.id) == ["a"])
        #expect(try await reopened.syncToken(of: entry) == "t")
    }

    @Test func anUnreadableFileIsReplaced() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 8192).write(to: file)
        _ = try await EventCache(LocalDatabase(at: file)).keep([calendar("work")], account: "one")
        #expect(try await EventCache(LocalDatabase(at: file)).read().calendars.map(\.id) == ["work"])
    }
}
