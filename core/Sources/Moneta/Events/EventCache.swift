import Foundation
import GRDB

public struct EventCache: Sendable {
    private let database: DatabaseQueue

    public init(at path: String) throws {
        do {
            try self.init(DatabaseQueue(path: path))
        } catch {
            try? FileManager.default.removeItem(atPath: path)
            try self.init(DatabaseQueue(path: path))
        }
    }

    package init() throws {
        try self.init(DatabaseQueue())
    }

    private init(_ database: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("calendars and events") { db in
            try db.execute(
                sql: """
                    CREATE TABLE calendar (
                        id TEXT PRIMARY KEY NOT NULL,
                        position INTEGER NOT NULL,
                        entry BLOB NOT NULL,
                        syncToken TEXT
                    );
                    CREATE TABLE event (
                        calendarId TEXT NOT NULL REFERENCES calendar(id) ON DELETE CASCADE,
                        id TEXT NOT NULL,
                        seriesId TEXT,
                        data BLOB NOT NULL,
                        PRIMARY KEY (calendarId, id)
                    );
                    """)
        }
        try migrator.migrate(database)
        self.database = database
    }

    public func read() async throws -> (calendars: [CalendarListEntry], events: [Event]) {
        try await database.read { db in
            let entries = try Self.entries(db)
            return (entries, try entries.flatMap { try Self.events(of: $0, db) })
        }
    }

    func token(of calendar: String) async throws -> String? {
        try await database.read { db in
            try String.fetchOne(db, sql: "SELECT syncToken FROM calendar WHERE id = ?", arguments: [calendar])
        }
    }

    func keep(_ entries: [CalendarListEntry]) async throws {
        let rows = try entries.enumerated().map { ($1.id, $0, try JSONEncoder().encode($1)) }
        try await database.write { db in
            for (id, position, entry) in rows {
                try db.execute(
                    sql: """
                        INSERT INTO calendar (id, position, entry) VALUES (?, ?, ?)
                        ON CONFLICT(id) DO UPDATE SET position = excluded.position, entry = excluded.entry
                        """,
                    arguments: [id, position, entry])
            }
            try db.execute(
                sql: "DELETE FROM calendar WHERE id NOT IN (\(databaseQuestionMarks(count: entries.count)))",
                arguments: StatementArguments(entries.map(\.id)))
        }
    }

    func save(
        _ items: [[String: JSON]], in entry: CalendarListEntry, colors: [String: Palette.Swatch], token: String?, replacing: Bool
    ) async throws -> [Event] {
        try await database.write { db in
            let encoder = JSONEncoder()
            if replacing {
                try db.execute(sql: "DELETE FROM event WHERE calendarId = ?", arguments: [entry.id])
            }
            let deleted = { (item: [String: JSON]) in item["status"]?.string == "cancelled" && item["recurringEventId"] == nil }
            for item in items.filter({ !deleted($0) }) + items.filter(deleted) {
                guard let id = item["id"]?.string else { continue }
                if !deleted(item), let event = Events.parsed(item, in: entry, colors: colors) {
                    try db.execute(
                        sql: "INSERT OR REPLACE INTO event (calendarId, id, seriesId, data) VALUES (?, ?, ?, ?)",
                        arguments: [entry.id, id, event.recurringEventId, try encoder.encode(event)])
                } else {
                    try db.execute(sql: "DELETE FROM event WHERE calendarId = ? AND (id = ? OR seriesId = ?)", arguments: [entry.id, id, id])
                }
            }
            try db.execute(sql: "UPDATE calendar SET syncToken = ? WHERE id = ?", arguments: [token, entry.id])
            return try Self.events(of: entry, db)
        }
    }

    public func clear() throws {
        try database.write { try $0.execute(sql: "DELETE FROM calendar") }
    }

    private static func entries(_ db: Database) throws -> [CalendarListEntry] {
        try Data.fetchAll(db, sql: "SELECT entry FROM calendar ORDER BY position").map { try JSONDecoder().decode(CalendarListEntry.self, from: $0) }
    }

    private static func events(of entry: CalendarListEntry, _ db: Database) throws -> [Event] {
        let decoder = JSONDecoder()
        return try Data.fetchAll(db, sql: "SELECT data FROM event WHERE calendarId = ?", arguments: [entry.id]).map { data in
            var event = try decoder.decode(Event.self, from: data)
            if event.colorId == nil { event.color = entry.backgroundColor }
            return event
        }
    }
}
