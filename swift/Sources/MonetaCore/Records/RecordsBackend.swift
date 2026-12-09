protocol RecordsBackend: Sendable {
    func apply(_ patches: [RecordPatch]) async throws(ProviderError) -> [String: Int64]
    func records(since seq: Int64) async throws(ProviderError) -> RecordPull
}

enum RecordPull: Sendable, Hashable {
    case changes(RecordChanges)
    case resync
}

struct RecordChanges: Sendable, Hashable, Codable {
    let seq: Int64
    let records: [BackendRecord]
}

struct BackendRecord: Sendable, Hashable, Codable {
    let kind: RecordKind
    let id: String
    let body: RecordBody
    let seq: Int64
    let deletedAt: Int64?

    init(_ key: RecordKey, body: RecordBody, seq: Int64, deletedAt: Int64?) {
        kind = key.kind
        id = key.id
        self.body = body
        self.seq = seq
        self.deletedAt = deletedAt
    }

    var key: RecordKey { RecordKey(kind: kind, id: id) }
}
