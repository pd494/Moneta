import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "database")

public struct LocalDatabase: Sendable {
    let queue: DatabaseQueue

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

    private static func open(_ file: URL) throws -> DatabaseQueue {
        var folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        do {
            return try migrated(DatabaseQueue(path: file.path))
        } catch let error as DatabaseError where [.SQLITE_CORRUPT, .SQLITE_NOTADB].contains(error.resultCode) {
            log.error("Replacing an unreadable database: \(error.localizedDescription)")
            for suffix in ["", "-journal"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
            return try migrated(DatabaseQueue(path: file.path))
        }
    }

    private static var inMemory: DatabaseQueue {
        do {
            return try migrated(DatabaseQueue())
        } catch {
            fatalError("An in-memory database did not open: \(error)")
        }
    }

    private static func migrated(_ queue: DatabaseQueue) throws -> DatabaseQueue {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("events", migrate: EventCache.createTables)
        migrator.registerMigration("eventWrites", migrate: CalendarWrites.createTable)
        migrator.registerMigration("todos", migrate: TodoCache.createTables)
        migrator.registerMigration("accounts", migrate: EventCache.createAccountTable)
        migrator.registerMigration("issues", migrate: IssueCache.createTable)
        try migrator.migrate(queue)
        return queue
    }
}
