struct TodoSync: Sendable {
    let store: Store
    let backend: any RecordsBackend

    func send(_ patch: RecordPatch) async throws(MonetaError) -> Settlement<Int64> {
        do {
            guard let seq = try await backend.apply([patch])[patch.patchID] else {
                return .failed(reason: "The backend did not acknowledge patch \(patch.patchID).")
            }
            return .confirmed(seq)
        } catch .unauthorized(let error) {
            throw error
        } catch {
            return Settlement(failure: error)
        }
    }

    func pull() async throws(MonetaError) -> Int {
        let cursor = try await store.read { try $0.recordCursor() }
        let (changes, replacing) = switch try await records(since: cursor) {
        case .changes(let changes): (changes, cursor == 0)
        case .resync: (try await snapshot(), true)
        }
        try await store.sync { try $0.apply(changes, replacing: replacing) }
        return changes.records.count
    }

    private func snapshot() async throws(MonetaError) -> RecordChanges {
        guard case .changes(let changes) = try await records(since: 0) else {
            throw .backend("The backend asked for a resync on a full pull.")
        }
        return changes
    }

    private func records(since seq: Int64) async throws(MonetaError) -> RecordPull {
        do { return try await backend.records(since: seq) } catch { throw error.monetaError }
    }
}
