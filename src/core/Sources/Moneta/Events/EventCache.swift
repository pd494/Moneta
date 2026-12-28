import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

public struct EventCache: Sendable {
    private let queue: DatabaseQueue

    public init(_ database: LocalDatabase) {
        queue = database.queue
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

    public func read() async throws -> LoadedCalendars {
        let (entries, rows, colors) = try await queue.read { db in
            let entries = try Data.fetchAll(db, sql: "SELECT entry FROM calendar ORDER BY (SELECT position FROM account WHERE id = calendar.account), account, position")
                .map { try JSONDecoder().decode(CalendarListEntry.self, from: $0) }
            let rows = try entries.map { entry in
                try Data.fetchAll(db, sql: "SELECT data FROM event WHERE account = ? AND calendar = ?", arguments: [entry.account, entry.id])
            }
            return (entries, rows, try Self.colors(db))
        }
        var loaded = LoadedCalendars()
        for account in entries.reduce(into: [String?]()) { if $0.last != $1.account { $0.append($1.account) } } {
            loaded.add(.calendars(entries.filter { $0.account == account }, account: account))
        }
        for (entry, rows) in zip(entries, rows) {
            loaded.add(.events(rows.compactMap { Self.event(from: $0, in: entry, colors: colors) }, calendar: entry.id, account: entry.account))
        }
        return loaded
    }

    func syncToken(of entry: CalendarListEntry) async throws -> String? {
        try await queue.read { db in
            try String.fetchOne(db, sql: "SELECT syncToken FROM calendar WHERE account = ? AND id = ?", arguments: [entry.account, entry.id])
        }
    }

    func palette() async throws -> [String: String] {
        try await queue.read(Self.colors)
    }

    func keep(palette: [String: Palette.Swatch]) async throws {
        try await queue.write { db in
            for (id, swatch) in palette {
                try db.execute(sql: "INSERT OR REPLACE INTO eventColor (id, background) VALUES (?, ?)", arguments: [id, swatch.background])
            }
        }
    }

    func keep(_ listed: [CalendarListEntry], account: String) async throws -> [CalendarListEntry] {
        let entries = listed.map { $0.owned(by: account) }
        try await queue.write { db in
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

    func save(_ items: [[String: JSON]], in entry: CalendarListEntry, syncToken: String?, replacing: Bool) async throws -> Events.Arrival? {
        let latest = Dictionary(items.compactMap { item in item["id"]?.string.map { ($0, item) } }) { $1 }
        let deleted = Set(latest.filter { $0.value["status"]?.string == "cancelled" && $0.value["recurringEventId"] == nil }.keys)
        let kept = latest.filter { !deleted.contains($0.key) && !deleted.contains($0.value["recurringEventId"]?.string ?? "") }
        let rows = try kept.map { id, item in (id: id, series: item["recurringEventId"]?.string, data: try Event.stored(item)) }
        let colors = try await queue.write { db in
            if replacing { try db.execute(sql: "DELETE FROM event WHERE account = ? AND calendar = ?", arguments: [entry.account, entry.id]) }
            for id in deleted {
                try db.execute(
                    sql: "DELETE FROM event WHERE account = ? AND calendar = ? AND (id = ? OR series = ?)", arguments: [entry.account, entry.id, id, id])
            }
            for row in rows { try Self.insert(row.data, id: row.id, series: row.series, calendar: entry.id, account: entry.account, db) }
            try db.execute(sql: "UPDATE calendar SET syncToken = ? WHERE account = ? AND id = ?", arguments: [syncToken, entry.account, entry.id])
            return try Self.colors(db)
        }
        let events = rows.compactMap { Self.event(from: $0.data, in: entry, colors: colors) }
        if replacing { return .events(events, calendar: entry.id, account: entry.account) }
        if latest.isEmpty { return nil }
        let unreadable = Set(kept.keys).subtracting(events.map(\.id))
        return .changes(events, deleted: deleted.union(unreadable), calendar: entry.id, account: entry.account)
    }

    public func apply(_ change: LoadedCalendars.Change) async throws {
        try await queue.write { try Self.apply(change, $0) }
    }

    static func apply(_ change: LoadedCalendars.Change, _ db: Database) throws {
        for event in change.removed {
            try db.execute(sql: "DELETE FROM event WHERE account = ? AND calendar = ? AND id = ?", arguments: [event.account, event.calendar, event.id])
        }
        for event in change.added {
            let listed = try Bool.fetchOne(db, sql: "SELECT 1 FROM calendar WHERE account = ? AND id = ?", arguments: [event.account, event.calendar])
            guard listed == true else { continue }
            try insert(event.stored, id: event.id, series: event.recurringEventId, calendar: event.calendar, account: event.account, db)
        }
    }

    func keep(accounts: [String]) async throws {
        try await queue.write { db in
            for account in try String.fetchAll(db, sql: "SELECT DISTINCT account FROM calendar") where !accounts.contains(account) {
                try db.execute(sql: "DELETE FROM calendar WHERE account = ?", arguments: [account])
            }
            try db.execute(sql: "DELETE FROM account")
            for (position, account) in accounts.enumerated() {
                try db.execute(sql: "INSERT INTO account (id, position) VALUES (?, ?)", arguments: [account, position])
            }
        }
    }

    public func forget(account: String) async throws {
        try await queue.write { try $0.execute(sql: "DELETE FROM calendar WHERE account = ?", arguments: [account]) }
    }

    public func clear() throws {
        try queue.write { try $0.execute(sql: "DELETE FROM calendar") }
    }

    private static func insert(_ data: Data, id: String, series: String?, calendar: String?, account: String?, _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO event (account, calendar, id, series, data) VALUES (?, ?, ?, ?, ?)",
            arguments: [account, calendar, id, series, data])
    }

    private static func colors(_ db: Database) throws -> [String: String] {
        let rows = try Row.fetchAll(db, sql: "SELECT id, background FROM eventColor")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], $0["background"]) })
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
