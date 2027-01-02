import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

public struct EventCache: Sendable {
    private let database: LocalDatabase

    public init(_ database: LocalDatabase) {
        self.database = database
    }

    static func createTables(_ db: Database) throws {
        try db.execute(
            sql: """
                CREATE TABLE calendar (
                    account TEXT NOT NULL,
                    id TEXT NOT NULL,
                    position INTEGER NOT NULL,
                    entry BLOB NOT NULL,
                    syncToken TEXT,
                    PRIMARY KEY (account, id)
                );
                CREATE TABLE event (
                    account TEXT NOT NULL,
                    calendar TEXT NOT NULL,
                    id TEXT NOT NULL,
                    series TEXT,
                    data BLOB NOT NULL,
                    PRIMARY KEY (account, calendar, id),
                    FOREIGN KEY (account, calendar) REFERENCES calendar(account, id) ON DELETE CASCADE
                );
                CREATE INDEX eventSeries ON event(account, calendar, series) WHERE series IS NOT NULL;
                CREATE TABLE eventColor (
                    id TEXT PRIMARY KEY NOT NULL,
                    background TEXT NOT NULL
                );
                """)
    }

    static func createAccountTable(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE account (id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL)")
    }

    @concurrent public func read() async throws -> LoadedCalendars {
        let (colors, accounts) = try await database.read { db in
            let accounts = try String.fetchAll(db, sql: "SELECT DISTINCT account FROM calendar ORDER BY (SELECT position FROM account WHERE id = calendar.account), account")
            return (
                try Self.colors(db),
                try accounts.map { account in
                    let calendars = try Row.fetchAll(db, sql: "SELECT id, entry FROM calendar WHERE account = ? ORDER BY position", arguments: [account])
                    return (
                        account,
                        try calendars.map { calendar in
                            let id: String = calendar["id"], entry: Data = calendar["entry"]
                            return (id, entry, try Data.fetchAll(db, sql: "SELECT data FROM event WHERE account = ? AND calendar = ?", arguments: [account, id]))
                        }
                    )
                }
            )
        }
        var loaded = LoadedCalendars()
        var readable: [(entry: CalendarListEntry, rows: [Data])] = []
        for (account, calendars) in accounts {
            var entries: [CalendarListEntry] = []
            for (id, data, rows) in calendars {
                do {
                    let entry = try JSONDecoder().decode(CalendarListEntry.self, from: data)
                    entries.append(entry)
                    readable.append((entry, rows))
                } catch {
                    log.error("Skipped the calendar \(id): \(error.localizedDescription)")
                    try await database.write { try $0.execute(sql: "DELETE FROM calendar WHERE account = ? AND id = ?", arguments: [account, id]) }
                }
            }
            loaded.add(.calendars(entries, account: account))
        }
        for (calendar, events) in zip(readable, await Self.events(in: readable, colors: colors)) {
            loaded.add(.events(events, calendar: calendar.entry.id, account: calendar.entry.account))
        }
        return loaded
    }

    func syncToken(of entry: CalendarListEntry) async throws -> String? {
        try await database.read { db in
            try String.fetchOne(db, sql: "SELECT syncToken FROM calendar WHERE account = ? AND id = ?", arguments: [entry.account, entry.id])
        }
    }

    func palette() async throws -> [String: String] {
        try await database.read(Self.colors)
    }

    func keep(colors: [String: String]) async throws {
        try await database.write { db in
            for (id, background) in colors {
                try db.execute(sql: "INSERT OR REPLACE INTO eventColor (id, background) VALUES (?, ?)", arguments: [id, background])
            }
        }
    }

    func keep(_ listed: [CalendarListEntry], account: String) async throws -> [CalendarListEntry] {
        let entries = listed.map { $0.owned(by: account) }
        try await database.write { db in
            let kept = Set(entries.map(\.id))
            for id in try String.fetchAll(db, sql: "SELECT id FROM calendar WHERE account = ?", arguments: [account]) where !kept.contains(id) {
                try db.execute(sql: "DELETE FROM calendar WHERE account = ? AND id = ?", arguments: [account, id])
            }
            for (position, entry) in entries.enumerated() {
                try db.execute(
                    sql: """
                        INSERT INTO calendar (account, id, position, entry) VALUES (?, ?, ?, ?)
                        ON CONFLICT (account, id) DO UPDATE SET position = excluded.position, entry = excluded.entry
                        """,
                    arguments: [account, entry.id, position, try JSONEncoder().encode(entry)])
            }
        }
        return entries
    }

    func save(_ items: [[String: JSON]], in entry: CalendarListEntry, syncToken: String?, replacing: Bool) async throws -> Events.Arrival {
        let latest = Dictionary(items.compactMap { item in item["id"]?.string.map { ($0, item) } }) { $1 }
        let deleted = Set(latest.filter { $0.value["status"]?.string == "cancelled" && $0.value["recurringEventId"] == nil }.keys)
        let kept = latest.filter { !deleted.contains($0.key) && !deleted.contains($0.value["recurringEventId"]?.string ?? "") }
        let rows = try kept.map { id, item in (id: id, series: item["recurringEventId"]?.string, data: try Event.stored(item)) }
        let colors = try await database.write { db in
            if replacing { try db.execute(sql: "DELETE FROM event WHERE account = ? AND calendar = ?", arguments: [entry.account, entry.id]) }
            for id in deleted {
                try db.execute(
                    sql: "DELETE FROM event WHERE account = ? AND calendar = ? AND (id = ? OR series = ?)", arguments: [entry.account, entry.id, id, id])
            }
            for row in rows {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO event (account, calendar, id, series, data) VALUES (?, ?, ?, ?, ?)",
                    arguments: [entry.account, entry.id, row.id, row.series, row.data])
            }
            try db.execute(sql: "UPDATE calendar SET syncToken = ? WHERE account = ? AND id = ?", arguments: [syncToken, entry.account, entry.id])
            return try Self.colors(db)
        }
        let events = rows.compactMap { Self.event(from: $0.data, in: entry, colors: colors) }
        if replacing { return .events(events, calendar: entry.id, account: entry.account) }
        let unreadable = Set(kept.keys).subtracting(events.map(\.id))
        return .changes(events, deleted: deleted.union(unreadable), calendar: entry.id, account: entry.account)
    }

    func keep(accounts: [String]) async throws {
        try await database.write { db in
            try db.execute(literal: "DELETE FROM calendar WHERE account NOT IN \(accounts)")
            try db.execute(sql: "DELETE FROM account")
            for (position, account) in accounts.enumerated() {
                try db.execute(sql: "INSERT INTO account (id, position) VALUES (?, ?)", arguments: [account, position])
            }
        }
    }

    public func forget(account: String) async throws {
        try await database.write { try $0.execute(sql: "DELETE FROM calendar WHERE account = ?", arguments: [account]) }
    }

    public func clear() throws {
        try database.write { try $0.execute(sql: "DELETE FROM calendar; DELETE FROM firstFrame") }
    }

    private static func colors(_ db: Database) throws -> [String: String] {
        let rows = try Row.fetchAll(db, sql: "SELECT id, background FROM eventColor")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], $0["background"]) })
    }

    private static func events(in calendars: [(entry: CalendarListEntry, rows: [Data])], colors: [String: String]) async -> [[Event]] {
        await withTaskGroup(of: (calendar: Int, start: Int, events: [Event]).self) { group in
            for (index, calendar) in calendars.enumerated() {
                for start in stride(from: 0, to: calendar.rows.count, by: 250) {
                    group.addTask { (index, start, calendar.rows[start...].prefix(250).compactMap { event(from: $0, in: calendar.entry, colors: colors) }) }
                }
            }
            let chunks = await group.reduce(into: []) { $0.append($1) }.sorted { $0.start < $1.start }
            return chunks.reduce(into: Array(repeating: [], count: calendars.count)) { $0[$1.calendar] += $1.events }
        }
    }

    static func event(from data: Data, in entry: CalendarListEntry, colors: [String: String]) -> Event? {
        do {
            var event = try Event(stored: data)
            event.calendar = entry.id
            event.account = entry.account
            event.color = event.colorId.flatMap { colors[$0] } ?? entry.backgroundColor
            return event
        } catch {
            log.error("Skipped an event in \(entry.id): \(error.localizedDescription)")
            return nil
        }
    }
}
