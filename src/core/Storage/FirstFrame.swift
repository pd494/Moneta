import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "firstFrame")

public struct FirstFrame: Sendable {
    public enum Part: String, Sendable { case events, health }

    private let database: LocalDatabase

    public init(_ database: LocalDatabase) {
        self.database = database
    }

    static func createTable(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE firstFrame (part TEXT PRIMARY KEY NOT NULL, data BLOB NOT NULL)")
    }

    public func read<Value: Decodable>(_ part: Part, as type: Value.Type = Value.self) -> Value? {
        do {
            return try database.read { try Data.fetchOne($0, sql: "SELECT data FROM firstFrame WHERE part = ?", arguments: [part.rawValue]) }
                .map { try JSONDecoder().decode(type, from: $0) }
        } catch {
            log.error("Reading the saved \(part.rawValue) failed: \(error.localizedDescription)")
            return nil
        }
    }

    @concurrent public func save(_ value: some Encodable & Sendable, as part: Part) async {
        do {
            let data = try JSONEncoder().encode(value)
            try Task.checkCancellation()
            try await database.write { try $0.execute(sql: "INSERT OR REPLACE INTO firstFrame (part, data) VALUES (?, ?)", arguments: [part.rawValue, data]) }
        } catch where Task.isCancelled {
        } catch {
            log.error("Saving the \(part.rawValue) failed: \(error.localizedDescription)")
        }
    }
}
