import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "todos")

struct TodoWrite: Codable {
    enum Effect: Codable {
        case markBlocks(Todo, done: Bool, only: [String]? = nil)
        case updateBlocks(Todo, from: Todo)
        case unblock([Todo])
    }

    var patches: [JSON]
    var effects: [Effect]
    var failingSince: Date?

    var onlyDeletes: Bool { patches.allSatisfy { $0["delete"] != nil } }
}

struct TodoRecord: Decodable {
    let kind: String
    let id: String
    let body: JSON
    let seq: Int
    let deletedAt: Double?
}

struct TodoCache {
    private struct Key: Hashable {
        let kind: String
        let id: String

        init(kind: String, id: String) {
            self.kind = kind
            self.id = id
        }

        init?(_ patch: JSON) {
            guard let kind = patch["kind"]?.string, let id = patch["id"]?.string else { return nil }
            self.init(kind: kind, id: id)
        }
    }

    static let link = "reminderLink"
    private static let todo = "todo"
    static let reminder = "reminder"

    private let database: LocalDatabase

    init(_ database: LocalDatabase) {
        self.database = database
    }

    static func createTables(_ db: Database) throws {
        try db.execute(
            sql: """
                CREATE TABLE todoRecord (
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    body BLOB NOT NULL,
                    PRIMARY KEY (kind, id)
                );
                CREATE TABLE todoWrite (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    data BLOB NOT NULL
                );
                CREATE TABLE todoCursor (seq INTEGER NOT NULL);
                """)
    }

    static func dropIssues(_ db: Database) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS issue")
        for row in try Row.fetchAll(db, sql: "SELECT id, data FROM todoWrite") {
            guard case .object(var write) = try JSONDecoder().decode(JSON.self, from: row["data"]), case .array(let effects)? = write["effects"] else { continue }
            write["effects"] = .array(effects.filter { $0["setIssue"] == nil })
            try db.execute(sql: "UPDATE todoWrite SET data = ? WHERE id = ?", arguments: [try JSONEncoder().encode(write), row["id"]])
        }
    }

    func seq() async throws -> Int? {
        try await database.read { try Int.fetchOne($0, sql: "SELECT seq FROM todoCursor") }
    }

    func bodies(_ kind: String) async throws -> [String: [String: JSON]] {
        try await database.read { db in
            var bodies = try Self.saved(kind, db)
            for (_, write) in try Self.unsent(db) {
                for patch in write.patches {
                    guard let key = Key(patch), key.kind == kind else { continue }
                    bodies[key.id] = Self.patched(bodies[key.id], by: patch)
                }
            }
            guard kind == Self.todo else { return bodies }
            return bodies.filter { $0.value["listId"] != .string(Todo.reminders) }.merging(try Self.saved(Self.reminder, db)) { $1 }
        }
    }

    func add(_ write: TodoWrite) async throws {
        try await database.write { db in
            var write = write
            write.patches = try write.patches.compactMap { try Self.keep($0, db) }
            if write.patches.isEmpty && write.effects.isEmpty { return }
            try db.execute(sql: "INSERT INTO todoWrite (data) VALUES (?)", arguments: [try JSONEncoder().encode(write)])
        }
    }

    func unsent() async throws -> [(id: Int, write: TodoWrite)] {
        try await database.read(Self.unsent)
    }

    func update(_ id: Int, to write: TodoWrite, saved patches: [JSON] = []) async throws {
        try await database.write { db in
            for patch in patches {
                guard let key = Key(patch) else { continue }
                try Self.store(Self.patched(try Self.body(of: key, db), by: patch), as: key, db)
            }
            try Self.replace(id, with: write, db)
        }
    }

    func dropRefused(_ id: Int, _ refused: TodoWrite) async throws {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM todoWrite WHERE id = ?", arguments: [id])
            let missing = try Set(refused.patches.compactMap(Key.init)).filter { try Self.body(of: $0, db) == nil }
            for (later, var write) in try Self.unsent(db) where later > id {
                write.patches.removeAll { Key($0).map(missing.contains) == true }
                try Self.replace(later, with: write, db)
            }
        }
    }

    func save(_ records: [TodoRecord], seq: Int, replacing: Bool) async throws -> Bool {
        try await database.write { db in
            if replacing { try db.execute(sql: "DELETE FROM todoRecord WHERE kind NOT IN (?, ?)", arguments: [Self.reminder, Self.link]) }
            var changed = false
            for record in records {
                let key = Key(kind: record.kind, id: record.id)
                var body: [String: JSON]?
                if record.deletedAt == nil, case .object(let fields) = record.body { body = fields }
                guard try Self.body(of: key, db) != body else { continue }
                try Self.store(body, as: key, db)
                changed = true
            }
            try db.execute(sql: "DELETE FROM todoCursor")
            try db.execute(sql: "INSERT INTO todoCursor (seq) VALUES (?)", arguments: [seq])
            return changed
        }
    }

    func clear() throws {
        try database.write { try $0.execute(sql: "DELETE FROM todoRecord; DELETE FROM todoCursor") }
    }

    private static func keep(_ patch: JSON, _ db: Database) throws -> JSON? {
        guard let key = Key(patch) else { return patch }
        let changes: [String: JSON]? = if case .object(let fields)? = patch["set"] { fields } else { nil }
        if key.kind == link {
            try store(changes, as: key, db)
            return nil
        }
        let here = Key(kind: reminder, id: key.id), kept = try body(of: here, db), reminders = JSON.string(Todo.reminders)
        if key == here {
            guard kept != nil, case .object(let fields) = patch else { return nil }
            return try keep(.object(fields.merging(["kind": .string(todo)]) { $1 }), db)
        }
        guard key.kind == todo, kept != nil || changes?["listId"] == reminders else { return patch }
        let shared = try unsent(db).flatMap(\.write.patches).filter { Key($0) == key }.reduce(try body(of: key, db)) { patched($0, by: $1) }
        let new = patched(kept ?? shared, by: patch)
        let stays = new?["listId"] == reminders
        if !stays, let new, (new["title"]?.string ?? "").utf16.count > 500 || (new["notes"]?.string ?? "").utf16.count > 20000 {
            throw HTTPError(413, "the reminder is too long to move")
        }
        try store(stays ? new : nil, as: here, db)
        if stays, kept != nil || shared == nil { return nil }
        guard let new else { return shared == nil ? nil : patch }
        return ["patchId": patch["patchId"]!, "kind": .string(key.kind), "id": .string(key.id), "set": .object(stays ? ["listId": reminders, "completedAt": .number((Date.now.timeIntervalSince1970 * 1000).rounded())] : ["completedAt": .null].merging(new) { $1 })]
    }

    private static func replace(_ id: Int, with write: TodoWrite, _ db: Database) throws {
        if write.patches.isEmpty && write.effects.isEmpty {
            try db.execute(sql: "DELETE FROM todoWrite WHERE id = ?", arguments: [id])
        } else {
            try db.execute(sql: "UPDATE todoWrite SET data = ? WHERE id = ?", arguments: [try JSONEncoder().encode(write), id])
        }
    }

    private static func unsent(_ db: Database) throws -> [(id: Int, write: TodoWrite)] {
        try Row.fetchAll(db, sql: "SELECT id, data FROM todoWrite ORDER BY id").compactMap { row in
            do {
                return (row["id"], try JSONDecoder().decode(TodoWrite.self, from: row["data"]))
            } catch {
                log.error("Skipped an unreadable to-do change: \(error.localizedDescription)")
                return nil
            }
        }
    }

    private static func patched(_ body: [String: JSON]?, by patch: JSON) -> [String: JSON]? {
        guard case .object(let fields)? = patch["set"] else { return nil }
        let complete = fields["value"] != nil || fields["orderKey"] != nil && (fields["title"] ?? fields["name"]) != nil
        guard body != nil || complete else { return nil }
        return (body ?? [:]).merging(fields) { _, new in new }
    }

    private static func saved(_ kind: String, _ db: Database) throws -> [String: [String: JSON]] {
        var bodies: [String: [String: JSON]] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, body FROM todoRecord WHERE kind = ?", arguments: [kind]) {
            bodies[row["id"]] = try JSONDecoder().decode([String: JSON].self, from: row["body"])
        }
        return bodies
    }

    private static func body(of key: Key, _ db: Database) throws -> [String: JSON]? {
        try Data.fetchOne(db, sql: "SELECT body FROM todoRecord WHERE kind = ? AND id = ?", arguments: [key.kind, key.id])
            .map { try JSONDecoder().decode([String: JSON].self, from: $0) }
    }

    private static func store(_ body: [String: JSON]?, as key: Key, _ db: Database) throws {
        guard let body else {
            return try db.execute(sql: "DELETE FROM todoRecord WHERE kind = ? AND id = ?", arguments: [key.kind, key.id])
        }
        try db.execute(
            sql: "INSERT OR REPLACE INTO todoRecord (kind, id, body) VALUES (?, ?, ?)",
            arguments: [key.kind, key.id, try JSONEncoder().encode(body)])
    }
}
