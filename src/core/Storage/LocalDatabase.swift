import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "database")

public struct LocalDatabase: Sendable {
    private static let kept = ["owner", CalendarWrites.table, CalendarChanges.table, "todoWrite", "todoRecord"]

    let queue: any DatabaseWriter

    public init(at file: URL) {
        do {
            queue = try Self.open(file)
        } catch {
            log.error("Opening the database failed: \(error.localizedDescription)")
            queue = Self.inMemory
        }
    }

    public init() {
        queue = Self.inMemory
    }

    func open(for person: String, launching: Bool) throws {
        try write { db in
            let owner = try String.fetchOne(db, sql: "SELECT person FROM owner")
            guard owner != person else { return }
            if owner != nil || !launching { try Self.clear(db) }
            try db.execute(sql: "DELETE FROM owner")
            try db.execute(sql: "INSERT INTO owner (person) VALUES (?)", arguments: [person])
        }
    }

    func clear() throws {
        try write(Self.clear)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        do { return try queue.read(value) } catch { try repair(after: error) }
        return try queue.read(value)
    }

    func read<T: Sendable>(_ value: @Sendable (Database) throws -> T) async throws -> T {
        do { return try await queue.read(value) } catch { try repair(after: error) }
        return try await queue.read(value)
    }

    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        do { return try queue.write(updates) } catch { try repair(after: error) }
        return try queue.write(updates)
    }

    func write<T: Sendable>(_ updates: @Sendable (Database) throws -> T) async throws -> T {
        do { return try await queue.write(updates) } catch { try repair(after: error) }
        return try await queue.write(updates)
    }

    private func repair(after error: any Error) throws {
        guard let damage = error as? DatabaseError, damage.isCorruption else { throw error }
        log.error("Repairing a damaged database: \(damage.localizedDescription)")
        try queue.barrierWriteWithoutTransaction { damaged in
            try Self.inMemory.writeWithoutTransaction { fresh in
                for table in Self.kept { Self.copy(table, from: damaged, to: fresh) }
                try fresh.backup(to: damaged)
            }
        }
    }

    private static func copy(_ table: String, from damaged: Database, to fresh: Database) {
        do {
            let rows = try Row.fetchCursor(damaged, sql: "SELECT * FROM \(table)")
            while let row = try rows.next() {
                try fresh.execute(
                    sql: "INSERT OR IGNORE INTO \(table) VALUES (\(databaseQuestionMarks(count: row.count)))", arguments: StatementArguments(row.databaseValues))
            }
        } catch {
            log.error("Some rows of \(table) were lost: \(error.localizedDescription)")
        }
    }

    private static func clear(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM firstFrame; DELETE FROM calendar; DELETE FROM account; DELETE FROM eventWrite; DELETE FROM calendarChange; DELETE FROM todoRecord; DELETE FROM todoCursor; DELETE FROM todoWrite")
    }

    private static func open(_ file: URL) throws -> DatabasePool {
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        do {
            return try pool(file)
        } catch let error as DatabaseError where error.isCorruption {
            log.error("Replacing an unreadable database: \(error.localizedDescription)")
            for suffix in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
            return try pool(file)
        }
    }

    private static func pool(_ file: URL) throws -> DatabasePool {
        let pool = try DatabasePool(path: file.path)
        try pool.writeWithoutTransaction { try $0.execute(sql: "PRAGMA synchronous = FULL") }
        return try migrated(pool)
    }

    private static var inMemory: DatabaseQueue {
        do {
            return try migrated(DatabaseQueue())
        } catch {
            fatalError("An in-memory database did not open: \(error)")
        }
    }

    private static func migrated<Writer: DatabaseWriter>(_ queue: Writer) throws -> Writer {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("events", migrate: EventCache.createTables)
        migrator.registerMigration("eventWrites") { try CalendarWrites.createTable(CalendarWrites.table, in: $0) }
        migrator.registerMigration("todos", migrate: TodoCache.createTables)
        migrator.registerMigration("accounts", migrate: EventCache.createAccountTable)
        migrator.registerMigration("owner") { try $0.execute(sql: "CREATE TABLE owner (person TEXT NOT NULL)") }
        migrator.registerMigration("calendarChanges") { try CalendarChanges.createTable(CalendarChanges.table, in: $0) }
        migrator.registerMigration("noIssues", migrate: TodoCache.dropIssues)
        migrator.registerMigration("firstFrame", migrate: FirstFrame.createTable)
        try migrator.migrate(queue)
        return queue
    }
}

extension DatabaseError {
    fileprivate var isCorruption: Bool { [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(resultCode) }
}
