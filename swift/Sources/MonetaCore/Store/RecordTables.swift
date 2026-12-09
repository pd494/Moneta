import GRDB

struct RemoteRecordRow: StoredRecord {
    static let databaseTableName = "remote_record"

    let kind: RecordKind
    let id: String
    let body: RecordBody
    let seq: Int64
}

struct RecordCursorRow: StoredRecord {
    static let databaseTableName = "record_cursor"

    let id: Int
    let seq: Int64
}

extension RecordKind: DatabaseValueConvertible {}

extension StoreReader {
    func remoteRecordBodies() throws -> [RecordKey: RecordBody] {
        try Dictionary(RemoteRecordRow.fetchAll(db).map { (RecordKey(kind: $0.kind, id: $0.id), $0.body) }) { $1 }
    }

    func recordCursor() throws -> Int64 {
        try RecordCursorRow.fetchOne(db, key: 1)?.seq ?? 0
    }
}

extension SyncTransaction {
    func apply(_ changes: RecordChanges, replacing: Bool) throws {
        if replacing { try RemoteRecordRow.deleteAll(db) }
        for record in changes.records {
            if record.deletedAt == nil {
                try RemoteRecordRow(kind: record.kind, id: record.id, body: record.body, seq: record.seq).upsert(db)
            } else {
                try RemoteRecordRow.deleteOne(db, key: record.key.row)
            }
        }
        try RecordCursorRow(id: 1, seq: changes.seq).upsert(db)
    }

    func acknowledge(_ entry: OutboxEntry, _ patch: RecordPatch, seq: Int64) throws {
        guard try OutboxEntry.deleteOne(db, key: entry.seq) else { return }
        switch patch.change {
        case .delete:
            try RemoteRecordRow.deleteOne(db, key: patch.record.row)
        case .set(let fields):
            let row = try RemoteRecordRow.fetchOne(db, key: patch.record.row)
            guard try seq > max(StoreReader(db: db).recordCursor(), row?.seq ?? 0) else { return }
            let body = (row?.body ?? [:]).merging(fields) { $1 }
            try RemoteRecordRow(kind: patch.record.kind, id: patch.record.id, body: body, seq: seq).upsert(db)
        }
    }
}

private extension RecordKey {
    var row: [String: any DatabaseValueConvertible] { ["kind": kind.rawValue, "id": id] }
}
