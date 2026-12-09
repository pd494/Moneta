import Foundation
import GRDB

final class Store: Sendable {
    private let writer: any DatabaseWriter

    init(file: URL?) throws(MonetaError) {
        do {
            writer = if let file { try DatabasePool(path: file.path) } else { try DatabaseQueue() }
            try Self.migrator.migrate(writer)
        } catch {
            throw .storage(String(describing: error))
        }
    }

    func send<T: Sendable>(_ body: @escaping @Sendable (SendTransaction) throws -> T) async throws(MonetaError) -> T {
        try await mapErrors { try await writer.write { try body(SendTransaction(db: $0)) } }
    }

    func sync<T: Sendable>(_ body: @escaping @Sendable (SyncTransaction) throws -> T) async throws(MonetaError) -> T {
        try await mapErrors { try await writer.write { try body(SyncTransaction(db: $0)) } }
    }

    func read<T: Sendable>(_ body: @escaping @Sendable (StoreReader) throws -> T) async throws(MonetaError) -> T {
        try await mapErrors { try await writer.read { try body(StoreReader(db: $0)) } }
    }

    func observe<T: Sendable & Equatable>(_ body: @escaping @Sendable (StoreReader) throws -> T) -> AsyncStream<T> {
        let observation = ValueObservation.tracking { try body(StoreReader(db: $0)) }.removeDuplicates()
        return AsyncStream { continuation in
            let cancellable = observation.start(
                in: writer,
                scheduling: .task,
                onError: { _ in continuation.finish() },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }

    private func mapErrors<T>(_ body: () async throws -> T) async throws(MonetaError) -> T {
        do {
            return try await body()
        } catch let error as MonetaError {
            throw error
        } catch {
            throw .storage(String(describing: error))
        }
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "remote_calendar") { t in
                t.column("account", .text).notNull()
                t.column("remote", .text).notNull()
                t.column("body", .jsonText).notNull()
                t.primaryKey(["account", "remote"])
            }
            try db.create(table: "remote_event") { t in
                t.primaryKey("id", .text)
                t.column("remote_id", .text).notNull()
                t.column("account", .text).notNull()
                t.column("calendar", .text).notNull()
                t.column("series_id", .text).indexed()
                t.column("start_utc", .double)
                t.column("series_end_utc", .double)
                t.column("todo_id", .text).indexed()
                t.column("cancelled", .boolean).notNull()
                t.column("body", .jsonText)
            }
            try db.create(index: "remote_event_span", on: "remote_event", columns: ["start_utc", "series_end_utc"])
            try db.create(table: "sync_cursor") { t in
                t.column("account", .text).notNull()
                t.column("calendar", .text).notNull()
                t.column("token", .text).notNull()
                t.primaryKey(["account", "calendar"])
            }
            try db.create(table: "outbox") { t in
                t.autoIncrementedPrimaryKey("seq")
                t.column("lane", .text).notNull()
                t.column("receipt", .text).notNull().indexed()
                t.column("op", .jsonText).notNull()
                t.column("state", .text).notNull()
                t.column("attempts", .integer).notNull()
                t.column("next_attempt_at", .datetime)
            }
            try db.create(index: "outbox_lane", on: "outbox", columns: ["lane", "seq"])
            try db.create(table: "receipt") { t in
                t.primaryKey("id", .text)
                t.column("lane", .text).notNull()
                t.column("undo", .jsonText).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.alter(table: "outbox") { $0.add(column: "last_error", .text) }
            try db.alter(table: "sync_cursor") { $0.add(column: "pulled_at", .datetime).notNull().defaults(to: Date.distantPast) }
        }
        migrator.registerMigration("occurrence-original-start") { db in
            try db.alter(table: "remote_event") { $0.add(column: "original_start", .jsonText) }
        }
        migrator.registerMigration("todo-records") { db in
            try db.create(table: "remote_record") { t in
                t.column("kind", .text).notNull()
                t.column("id", .text).notNull()
                t.column("body", .jsonText).notNull()
                t.column("seq", .integer).notNull()
                t.primaryKey(["kind", "id"])
            }
            try db.create(table: "record_cursor") { t in
                t.primaryKey("id", .integer)
                t.column("seq", .integer).notNull()
            }
        }
        return migrator
    }
}

struct StoreReader {
    let db: Database
}

struct SendTransaction {
    let db: Database
    var reader: StoreReader { StoreReader(db: db) }
}

struct SyncTransaction {
    let db: Database
}

protocol StoredRecord: Codable, FetchableRecord, PersistableRecord {}

extension StoredRecord {
    static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
}
