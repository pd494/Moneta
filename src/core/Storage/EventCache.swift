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
        try await queue.read { db in
            var loaded = LoadedCalendars()
            let colors = try Self.colors(db)
            for account in try String.fetchAll(db, sql: "SELECT DISTINCT account FROM calendar ORDER BY (SELECT position FROM account WHERE id = calendar.account), account") {
                let entries = try Data.fetchAll(db, sql: "SELECT entry FROM calendar WHERE account = ? ORDER BY position", arguments: [account])
                    .map { try JSONDecoder().decode(CalendarListEntry.self, from: $0) }
                loaded.add(.calendars(entries, account: account))
                for entry in entries {
                    let rows = try Data.fetchAll(db, sql: "SELECT data FROM event WHERE account = ? AND calendar = ?", arguments: [account, entry.id])
                    loaded.add(.events(rows.compactMap { Self.event(from: $0, in: entry, colors: colors) }, calendar: entry.id, account: account))
                }
            }
            return loaded
        }
    }

    func syncToken(of entry: CalendarListEntry) async throws -> String? {
        try await queue.read { db in
            try String.fetchOne(db, sql: "SELECT syncToken FROM calendar WHERE account = ? AND id = ?", arguments: [entry.account, entry.id])
        }
    }

    func palette() async throws -> [String: String] {
        try await queue.read(Self.colors)
    }

    func keep(colors: [String: String]) async throws {
        try await queue.write { db in
            for (id, background) in colors {
                try db.execute(sql: "INSERT OR REPLACE INTO eventColor (id, background) VALUES (?, ?)", arguments: [id, background])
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

    func save(_ items: [[String: JSON]], in entry: CalendarListEntry, syncToken: String?, replacing: Bool) async throws -> Events.Arrival {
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
        try await queue.write { db in
            try db.execute(literal: "DELETE FROM calendar WHERE account NOT IN \(accounts)")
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

    private static func colors(_ db: Database) throws -> [String: String] {
        let rows = try Row.fetchAll(db, sql: "SELECT id, background FROM eventColor")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["id"], $0["background"]) })
    }

    static func label(_ id: String, in calendar: String) -> String { "\(calendar) \(id)" }

    static func event(from data: Data, in entry: CalendarListEntry, colors: [String: String]) -> Event? {
        do {
            var event = try Event(stored: data)
            event.calendar = entry.id
            event.account = entry.account
            event.color = [event.eventLabelId.map { label($0, in: entry.id) }, event.colorId].lazy.compactMap { $0.flatMap { colors[$0] } }.first ?? entry.backgroundColor
            return event
        } catch {
            log.error("Skipped an event in \(entry.id): \(error.localizedDescription)")
            return nil
        }
    }
}
