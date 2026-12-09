import Foundation
import GRDB

struct OutboxEntry: StoredRecord, Sendable {
    enum State: String, Codable, Sendable { case ready, failed }

    static let databaseTableName = "outbox"

    var seq: Int64?
    let lane: Lane
    let receipt: ReceiptID
    let op: ProviderOp
    var state: State
    var attempts: Int
    var nextAttemptAt: Date?
}

struct ReceiptRow: StoredRecord {
    static let databaseTableName = "receipt"

    let id: ReceiptID
    let lane: Lane
    let undo: [ProviderOp]
}

extension Lane: RawRepresentable, Codable, DatabaseValueConvertible {}

extension StoreReader {
    func outbox() throws -> [OutboxEntry] {
        try OutboxEntry.order(Column("seq")).fetchAll(db)
    }

    func pendingOps() throws -> [ProviderOp] {
        try outbox().filter { $0.state == .ready }.map(\.op)
    }

    func undo(of receipt: ReceiptID) throws -> StoredUndo? {
        try ReceiptRow.fetchOne(db, key: receipt.rawValue).map { StoredUndo(lane: $0.lane, ops: $0.undo) }
    }
}

extension SendTransaction {
    func snapshot(for command: Command) throws -> PlanningSnapshot {
        try PlanningSnapshot(
            calendars: Dictionary(reader.calendars().map { ($0.id, $0) }) { $1 },
            events: reader.projectedEvents(command.eventIDs).mapValues(\.event),
            undo: command.undoneReceipt.flatMap(reader.undo)
        )
    }

    func append(_ plan: Plan, receipt: ReceiptID) throws {
        if let undone = plan.undoing {
            try ReceiptRow.deleteOne(db, key: undone.rawValue)
        }
        for op in plan.ops {
            try OutboxEntry(lane: plan.lane, receipt: receipt, op: op, state: .ready, attempts: 0).insert(db)
        }
        if let undo = plan.undo {
            try ReceiptRow(id: receipt, lane: plan.lane, undo: undo).insert(db)
        }
    }
}

extension SyncTransaction {
    func confirm(_ entry: OutboxEntry, _ outcome: ProviderOutcome) throws {
        guard try OutboxEntry.deleteOne(db, key: entry.seq) else { return }
        switch outcome {
        case .event(let event, let remoteID): try RemoteEventRow(event, remoteID: remoteID).upsert(db)
        case .removed(let id): try RemoteEventRow.deleteOne(db, key: id.rawValue)
        }
    }

    func recordAttempt(_ entry: OutboxEntry) throws {
        try OutboxEntry.filter(key: entry.seq).updateAll(db, Column("attempts") += 1)
    }

    func fail(_ entry: OutboxEntry) throws {
        try OutboxEntry
            .filter(Column("receipt") == entry.receipt.rawValue && Column("seq") >= entry.seq)
            .updateAll(db, Column("state").set(to: OutboxEntry.State.failed.rawValue))
    }
}
