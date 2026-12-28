import Foundation
import GRDB
import os

private let log = Logger(subsystem: "app.moneta", category: "issues")

public struct IssueCache: Sendable {
    private let queue: DatabaseQueue

    public init(_ database: LocalDatabase) {
        queue = database.queue
    }

    static func createTable(_ db: Database) throws {
        try db.execute(sql: "CREATE TABLE issue (account TEXT PRIMARY KEY NOT NULL, data BLOB NOT NULL)")
    }

    public func issues(of account: String) async throws -> [Issue]? {
        let data = try await queue.read { try Data.fetchOne($0, sql: "SELECT data FROM issue WHERE account = ?", arguments: [account]) }
        return try data.map { try JSONDecoder().decode([Issue].self, from: $0) }
    }

    public func keep(_ issues: [Issue], of account: String) {
        save { try $0.execute(sql: "INSERT OR REPLACE INTO issue (account, data) VALUES (?, ?)", arguments: [account, try JSONEncoder().encode(issues)]) }
    }

    public func forget(_ account: String) {
        save { try $0.execute(sql: "DELETE FROM issue WHERE account = ?", arguments: [account]) }
    }

    public func clear() {
        save { try $0.execute(sql: "DELETE FROM issue") }
    }

    private func save(_ update: @escaping @Sendable (Database) throws -> Void) {
        queue.asyncWrite(update) { _, result in
            if case .failure(let error) = result { log.error("Saving issues failed: \(error.localizedDescription)") }
        }
    }
}
