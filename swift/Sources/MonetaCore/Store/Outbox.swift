import Foundation
import GRDB

struct OutboxEntry: StoredRecord, Sendable {
    enum State: String, Codable, Sendable { case ready, failed }

    static let databaseTableName = "outbox"

    var seq: Int64?
    let lane: Lane
    let receipt: ReceiptID
    let op: OutboxOp
    var state: State
    var attempts: Int
    var nextAttemptAt: Date?
    var lastError: String?

    var delivery: OutboxItem.Delivery {
        switch (state, nextAttemptAt) {
        case (.failed, _): .failed
        case (.ready, let next?): .backingOff(until: next)
        case (.ready, nil): .pending
        }
    }

    func isDue(at now: Date) -> Bool {
        state == .ready && (nextAttemptAt ?? now) <= now
    }

    var item: OutboxItem? {
        seq.map {
            OutboxItem(
                id: OutboxItem.ID(seq: $0), lane: lane.rawValue, action: op.action, event: op.address?.event,
                delivery: delivery, attempts: attempts, lastError: lastError
            )
        }
    }
}

struct ReceiptRow: StoredRecord {
    static let databaseTableName = "receipt"

    let id: ReceiptID
    let lane: Lane
    let undo: [OutboxOp]
}

extension Lane: RawRepresentable, Codable, DatabaseValueConvertible {}

extension StoreReader {
    func outbox() throws -> [OutboxEntry] {
        try OutboxEntry.order(Column("seq")).fetchAll(db)
    }

    func status() throws -> SyncStatus {
        let deliveries = try outbox().map(\.delivery)
        return try SyncStatus(
            pending: deliveries.count { $0 == .pending },
            backingOff: deliveries.count { if case .backingOff = $0 { true } else { false } },
            failed: deliveries.count { $0 == .failed },
            lastPull: lastPulls()
        )
    }

    func undo(of receipt: ReceiptID) throws -> StoredUndo? {
        try ReceiptRow.fetchOne(db, key: receipt.rawValue).map { StoredUndo(lane: $0.lane, ops: $0.undo) }
    }
}

extension SendTransaction {
    func snapshot(for command: Command) throws -> PlanningSnapshot {
        try PlanningSnapshot(
            calendars: Dictionary(reader.calendars().map { ($0.id, $0) }) { $1 },
            projection: reader.projection(of: command.eventIDs),
            records: reader.records(),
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

    func retry(_ op: OutboxItem.ID) throws {
        try failedPlan(containing: op).updateAll(
            db,
            Column("state").set(to: OutboxEntry.State.ready.rawValue),
            Column("attempts").set(to: 0),
            Column("next_attempt_at").set(to: nil),
            Column("last_error").set(to: nil)
        )
    }

    func drop(_ op: OutboxItem.ID) throws {
        try failedPlan(containing: op).deleteAll(db)
    }

    private func failedPlan(containing op: OutboxItem.ID) throws -> QueryInterfaceRequest<OutboxEntry> {
        guard let entry = try OutboxEntry.fetchOne(db, key: op.seq), entry.state == .failed else {
            throw MonetaError.noFailedOp(op)
        }
        return OutboxEntry.filter(Column("receipt") == entry.receipt.rawValue && Column("state") == OutboxEntry.State.failed.rawValue)
    }
}

extension SyncTransaction {
    func confirm(_ entry: OutboxEntry, _ outcome: ProviderOutcome) throws {
        guard try OutboxEntry.deleteOne(db, key: entry.seq) else { return }
        switch outcome {
        case .event(let event, let remoteID): try RemoteEventRow(event, remoteID: remoteID).upsert(db)
        case .removed(let id): try RemoteEventRow.filter(Column("id") == id.rawValue || Column("series_id") == id.rawValue).deleteAll(db)
        case .cancelled(let key, let calendar): try RemoteEventRow(cancelled: key, in: calendar).upsert(db)
        case .calendars(let calendars, let account):
            try replaceCalendars(calendars, of: account)
            if case .provider(.calendar(.clear(let id))) = entry.op { try discardEvents(of: id) }
        }
    }

    func backOff(_ entry: OutboxEntry, until next: Date, reason: String) throws {
        try OutboxEntry.filter(key: entry.seq).updateAll(
            db, Column("attempts") += 1, Column("next_attempt_at").set(to: next), Column("last_error").set(to: reason)
        )
    }

    func fail(_ entry: OutboxEntry, reason: String) throws {
        try OutboxEntry.filter(key: entry.seq).updateAll(db, Column("attempts") += 1)
        try OutboxEntry
            .filter(Column("receipt") == entry.receipt.rawValue && Column("seq") >= entry.seq)
            .updateAll(db, Column("state").set(to: OutboxEntry.State.failed.rawValue), Column("last_error").set(to: reason))
    }
}
