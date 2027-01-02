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
    let database = LocalDatabase()
    let cache: EventCache
    let work: CalendarListEntry
    let home: CalendarListEntry

    init() async throws {
        cache = EventCache(database)
        let kept = try await cache.keep([calendar("work"), calendar("home")], account: "one")
        (work, home) = (kept[0], kept[1])
    }

    @discardableResult func save(_ items: [[String: JSON]], in entry: CalendarListEntry? = nil, syncToken: String = "t", replacing: Bool = false) async throws -> LoadedCalendars {
        var loaded = try await cache.read()
        loaded.add(try await cache.save(items, in: entry ?? work, syncToken: syncToken, replacing: replacing))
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
        #expect(try await cache.read().events.map(\.account) == ["one"])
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

    @Test func aCalendarThatNoLongerDecodesIsListedAgainAndTheOthersStay() async throws {
        try await save([titled("a")], replacing: true)
        try await save([titled("h")], in: home, replacing: true)
        try await database.queue.write { try $0.execute(sql: "UPDATE calendar SET entry = '{}' WHERE id = 'work'") }
        let saved = try await cache.read()
        #expect(saved.calendars.map(\.id) == ["home"] && saved.events.map(\.id) == ["h"])
        #expect(try await cache.syncToken(of: work) == nil)
    }

    @Test func manyEventsKeepTheirOrderInEachCalendar() async throws {
        let ids = (0..<1_234).map { "\($0)" }
        for entry in [work, home] { try await save(ids.map { try titled($0) }, in: entry, replacing: true) }
        let stored = try await database.queue.read { try String.fetchAll($0, sql: "SELECT id FROM event WHERE calendar = 'work'") }
        let events = try await cache.read().events
        #expect(events.filter { $0.calendar == "work" }.map(\.id) == stored)
        #expect(events.count == 2 * ids.count)
    }

    @Test func clearingRemovesEverything() async throws {
        try await save([titled("a")], replacing: true)
        try cache.clear()
        let saved = try await cache.read()
        #expect(saved.calendars.isEmpty && saved.events.isEmpty)
    }
}

struct FirstFrameTests {
    private let january = DateInterval(start: at("2027-01-01", newYork), end: at("2027-02-01", newYork))

    @Test func theSavedWindowDrawsTheSameEvents() async throws {
        let database = LocalDatabase(), cache = EventCache(database), frame = FirstFrame(database)
        let entry = try await cache.keep([calendar("work")], account: "one")[0]
        let old = try item(#"{"id":"old","start":{"date":"2026-01-01"},"end":{"date":"2026-01-02"}}"#)
        let skipped = try cancelled("s_1", of: "s", on: "2027-01-11 09:00"), later = try cancelled("s_2", of: "s", on: "2027-06-07 09:00")
        _ = try await cache.save([titled("a"), old, weekly("s"), skipped, later], in: entry, syncToken: nil, replacing: true)
        let everything = Occurrences(try await cache.read().events, zone: newYork)
        await frame.save(everything.items(in: january), as: .events)
        let saved: [Event] = try #require(frame.read(.events))
        #expect(Set(saved.map(\.id)) == ["a", "s", "s_1"])
        let shown = Occurrences(saved, zone: newYork).occurrences(in: january)
        #expect(shown.map(\.start) == everything.occurrences(in: january).map(\.start))
        #expect(saved.allSatisfy { $0.calendar == "work" && $0.account == "one" && $0.color == "#111111" })
    }

    @Test func signingOutAndAnotherPersonForgetIt() async throws {
        let database = LocalDatabase(), frame = FirstFrame(database)
        try database.open(for: "one", launching: true)
        await frame.save(["a"], as: .health)
        try database.open(for: "one", launching: true)
        #expect(frame.read(.health) == ["a"])
        try database.open(for: "two", launching: true)
        #expect(frame.read(.health, as: [String].self) == nil)
        await frame.save(["b"], as: .health)
        try database.clear()
        #expect(frame.read(.health, as: [String].self) == nil)
    }

    @Test func anUnreadableFrameIsIgnored() async throws {
        let frame = FirstFrame(LocalDatabase())
        await frame.save("not events", as: .events)
        #expect(frame.read(.events, as: [Event].self) == nil)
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

    @Test func aDatabaseFromBeforeWriteAheadLoggingKeepsItsData() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await EventCache(LocalDatabase(at: file)).keep([calendar("work")], account: "one")
        let old = try DatabaseQueue(path: file.path)
        let journal = try await old.writeWithoutTransaction { try String.fetchOne($0, sql: "PRAGMA journal_mode = DELETE") }
        #expect(journal == "delete")
        try old.close()
        let database = LocalDatabase(at: file)
        #expect(try await EventCache(database).read().calendars.map(\.id) == ["work"])
        let (reopened, synchronous) = try await database.queue.writeWithoutTransaction { db in
            (try String.fetchOne(db, sql: "PRAGMA journal_mode"), try Int.fetchOne(db, sql: "PRAGMA synchronous"))
        }
        #expect(reopened == "wal" && synchronous == 2)
    }

    @Test func updatingTheAppKeepsSavedEventsAndUnsentChanges() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let database = LocalDatabase(at: file)
            try database.open(for: "me", launching: true)
            let entry = try await EventCache(database).keep([calendar("work")], account: "one")[0]
            _ = try await EventCache(database).save([titled("a"), weekly("s")], in: entry, syncToken: "t", replacing: true)
        }
        let old = try DatabaseQueue(path: file.path)
        try await old.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA journal_mode = DELETE; DROP TABLE firstFrame; DELETE FROM grdb_migrations WHERE identifier = 'firstFrame'")
            for table in ["eventWrite", "calendarChange", "todoWrite"] { try db.execute(sql: "INSERT INTO \(table) (id, data) VALUES (7, x'7B7D')") }
        }
        try old.close()
        let database = LocalDatabase(at: file)
        try database.open(for: "me", launching: true)
        let cache = EventCache(database), saved = try await cache.read()
        #expect(Set(saved.events.map(\.id)) == ["a", "s"])
        #expect(try await cache.syncToken(of: saved.calendars[0]) == "t")
        for table in ["eventWrite", "calendarChange", "todoWrite"] {
            #expect(try await database.read { try Int.fetchAll($0, sql: "SELECT id FROM \(table)") } == [7])
        }
        await FirstFrame(database).save(saved.events, as: .events)
        #expect(FirstFrame(database).read(.events, as: [Event].self)?.count == 2)
    }

    private func damage(_ name: String, in database: LocalDatabase) throws {
        let root = try database.queue.writeWithoutTransaction { db in
            try db.checkpoint(.truncate)
            return try Int.fetchOne(db, sql: "SELECT rootpage FROM sqlite_master WHERE name = ?", arguments: [name])
        }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seek(toOffset: UInt64((try #require(root) - 1) * 4096))
        try handle.write(contentsOf: Data(repeating: 7, count: 4096))
        try handle.close()
    }

    @Test(arguments: ["calendar", "event", "eventColor", "eventSeries", "todoRecord", "owner"]) func aDamagedPageIsRepairedAndUnsentChangesStay(table: String) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let database = LocalDatabase(at: file)
            try database.open(for: "me", launching: true)
            let cache = EventCache(database)
            let entry = try await cache.keep([calendar("work")], account: "one")[0]
            _ = try await cache.save([titled("old")], in: entry, syncToken: "t", replacing: true)
            try await TodoCache(database).add(TodoWrite(patches: [["kind": .string("todo")]], effects: []))
            try await database.queue.write { try $0.execute(sql: "INSERT INTO eventWrite (id, data) VALUES (7, 'e'); INSERT INTO calendarChange (id, data) VALUES (8, 'c'); INSERT INTO todoRecord (kind, id, body) VALUES ('todo', 'x', '{}')") }
            try damage(table, in: database)
        }
        let database = LocalDatabase(at: file)
        let cache = EventCache(database)
        try database.open(for: "me", launching: true)
        _ = try await cache.read()
        _ = try await TodoCache(database).bodies("todo")
        let occurrence = try item(#"{"id":"s_1","recurringEventId":"s","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#)
        func sync() async throws {
            let entry = try await cache.keep([calendar("work")], account: "one")[0]
            _ = try await cache.save([occurrence], in: entry, syncToken: "t", replacing: true)
        }
        do { try await sync() } catch { try await sync() }
        let reopened = LocalDatabase(at: file)
        #expect(try await EventCache(reopened).read().events.map(\.id) == ["s_1"])
        #expect(try await TodoCache(reopened).unsent().count == 1)
        let (check, owner, unsent) = try await reopened.queue.read { db in
            (
                try String.fetchAll(db, sql: "PRAGMA integrity_check"), try String.fetchAll(db, sql: "SELECT person FROM owner"),
                try Int.fetchAll(db, sql: "SELECT id FROM eventWrite UNION ALL SELECT id FROM calendarChange")
            )
        }
        #expect(check == ["ok"] && owner == ["me"] && unsent == [7, 8])
    }

    @Test func clearingADamagedDatabaseForgetsUnsentChanges() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = LocalDatabase(at: file)
        try await TodoCache(database).add(TodoWrite(patches: [["kind": .string("todo")]], effects: []))
        try damage("calendar", in: database)
        let damaged = LocalDatabase(at: file)
        try damaged.clear()
        #expect(try await TodoCache(damaged).unsent().isEmpty)
        #expect(try await EventCache(damaged).read().calendars.isEmpty)
    }
}
