import Foundation

struct FakeRecords: Codable {
    private var seq: Int64 = 0
    private var floor: Int64 = 0
    private var records: [RecordKey: BackendRecord] = [:]
    private var applied: [String: Int64] = [:]

    mutating func apply(_ patch: RecordPatch, at now: Date) -> Int64 {
        if let seq = applied[patch.patchID] { return seq }
        if let current = records[patch.record], current.deletedAt != nil {
            applied[patch.patchID] = current.seq
            return current.seq
        }
        seq += 1
        records[patch.record] = switch patch.change {
        case .set(let fields):
            BackendRecord(patch.record, body: (records[patch.record]?.body ?? [:]).merging(fields) { $1 }, seq: seq, deletedAt: nil)
        case .delete:
            BackendRecord(patch.record, body: [:], seq: seq, deletedAt: Int64((now.timeIntervalSince1970 * 1000).rounded()))
        }
        applied[patch.patchID] = seq
        return seq
    }

    func pull(since: Int64) -> RecordPull {
        guard since == 0 || since >= floor else { return .resync }
        return .changes(RecordChanges(seq: seq, records: records.values.filter { $0.seq > since }.sorted { $0.seq < $1.seq }))
    }

    mutating func collectTombstones() {
        floor = records.values.filter { $0.deletedAt != nil }.map(\.seq).reduce(floor, max)
        records = records.filter { $0.value.deletedAt == nil }
    }
}

extension FakeCalendarProvider: RecordsBackend {
    func apply(_ patches: [RecordPatch]) async throws(ProviderError) -> [String: Int64] {
        let fault = try injectedFault()
        let now = Date()
        let acks = mutate { state in patches.map { ($0.patchID, state.records.apply($0, at: now)) } }
        if fault == .crashAfterApply { throw .transient("Injected crash after apply") }
        return Dictionary(acks) { $1 }
    }

    func records(since seq: Int64) async throws(ProviderError) -> RecordPull {
        state.withLock { $0.records.pull(since: seq) }
    }

    func collectRecordTombstones() {
        mutate { $0.records.collectTombstones() }
    }
}
