import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "todos")

struct TodoWrite: Codable {
    enum Effect: Codable {
        case setIssue(IssueSource, open: Bool)
        case markBlocks(Todo, done: Bool)
        case updateBlocks(Todo, from: Todo)
        case unblock([Todo])
    }

    var patches: [JSON]
    var effects: [Effect]
    var failures = 0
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

    private let queue: DatabaseQueue

    init(_ database: LocalDatabase) {
        queue = database.queue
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

    func seq() async throws -> Int? {
        try await queue.read { try Int.fetchOne($0, sql: "SELECT seq FROM todoCursor") }
    }

    func bodies(_ kind: String) async throws -> [(id: String, body: [String: JSON])] {
        try await queue.read { db in
            var bodies: [String: [String: JSON]] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, body FROM todoRecord WHERE kind = ?", arguments: [kind]) {
                bodies[row["id"]] = try JSONDecoder().decode([String: JSON].self, from: row["body"])
            }
            for (_, write) in try Self.unsent(db) {
                for patch in write.patches where patch["kind"]?.string == kind {
                    guard let id = patch["id"]?.string else { continue }
                    bodies[id] = Self.patched(bodies[id], by: patch)
                }
            }
            return bodies.map { (id: $0.key, body: $0.value) }
        }
    }

    func add(_ write: TodoWrite) async throws {
        try await queue.write { try $0.execute(sql: "INSERT INTO todoWrite (data) VALUES (?)", arguments: [try JSONEncoder().encode(write)]) }
    }

    func unsent() async throws -> [(id: Int, write: TodoWrite)] {
        try await queue.read(Self.unsent)
    }

    func update(_ id: Int, to write: TodoWrite, saved patches: [JSON] = []) async throws {
        try await queue.write { db in
            for patch in patches {
                guard let key = Key(patch) else { continue }
                try Self.store(Self.patched(try Self.body(of: key, db), by: patch), as: key, db)
            }
            if write.patches.isEmpty && write.effects.isEmpty {
                try db.execute(sql: "DELETE FROM todoWrite WHERE id = ?", arguments: [id])
            } else {
                try db.execute(sql: "UPDATE todoWrite SET data = ? WHERE id = ?", arguments: [try JSONEncoder().encode(write), id])
            }
        }
    }

    func drop(_ id: Int) async throws {
        try await queue.write { try $0.execute(sql: "DELETE FROM todoWrite WHERE id = ?", arguments: [id]) }
    }

    func dropRefused(_ id: Int, _ refused: TodoWrite) async throws {
        try await queue.write { db in
            try db.execute(sql: "DELETE FROM todoWrite WHERE id = ?", arguments: [id])
            let missing = try Set(refused.patches.compactMap(Key.init)).filter { try Self.body(of: $0, db) == nil }
            for (later, var write) in try Self.unsent(db) where later > id {
                write.patches.removeAll { Key($0).map(missing.contains) == true }
                try db.execute(sql: "UPDATE todoWrite SET data = ? WHERE id = ?", arguments: [try JSONEncoder().encode(write), later])
            }
        }
    }

    func save(_ records: [TodoRecord], seq: Int) async throws -> Bool {
        try await queue.write { db in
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

    func forgetRecords() async throws {
        try await queue.write { try $0.execute(sql: "DELETE FROM todoRecord; DELETE FROM todoCursor") }
    }

    func clear() throws {
        try queue.write { try $0.execute(sql: "DELETE FROM todoRecord; DELETE FROM todoCursor; DELETE FROM todoWrite") }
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
        guard case .object(let fields)? = patch["set"], body != nil || fields["orderKey"] != nil && (fields["title"] ?? fields["name"]) != nil else { return nil }
        return (body ?? [:]).merging(fields) { _, new in new }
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
