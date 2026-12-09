import Foundation

extension BackendClient: RecordsBackend {
    func apply(_ patches: [RecordPatch]) async throws(ProviderError) -> [String: Int64] {
        let body = try? JSONEncoder().encode(PatchesWire(patches: patches))
        let wire = try await records(AcksWire.self, "POST", "v1/records/patches", body: body)
        return Dictionary(wire.acks.map { ($0.patchId, $0.seq) }) { $1 }
    }

    func records(since seq: Int64) async throws(ProviderError) -> RecordPull {
        let wire = try await records(PullWire.self, "GET", "v1/records", query: [URLQueryItem(name: "since", value: String(seq))])
        if wire.resync == true { return .resync }
        guard let seq = wire.seq, let records = wire.records else { throw .rejected("The backend sent an unreadable record reply.") }
        return .changes(RecordChanges(seq: seq, records: records))
    }

    private func records<Wire: Decodable>(
        _ type: Wire.Type, _ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil
    ) async throws(ProviderError) -> Wire {
        let reply: (status: Int, body: Data)
        do { reply = try await exchange(method, path, query: query, body: body) } catch .signedOut {
            throw .unauthorized(.signedOut)
        } catch {
            throw .transient(error.localizedDescription)
        }
        guard (200..<300).contains(reply.status) else {
            let failure = Self.failure(status: reply.status, body: reply.body, account: nil)
            if reply.status == 401 { throw .unauthorized(failure) }
            let permanent = (400..<500).contains(reply.status) && ![408, 429].contains(reply.status)
            throw permanent ? .rejected(failure.localizedDescription) : .transient(failure.localizedDescription)
        }
        do { return try JSONDecoder().decode(type, from: reply.body) } catch {
            throw .rejected("The backend sent an unreadable record reply.")
        }
    }
}

private struct PatchesWire: Encodable {
    let patches: [RecordPatch]
}

private struct AcksWire: Decodable {
    struct Ack: Decodable {
        let patchId: String
        let seq: Int64
    }

    let acks: [Ack]
}

private struct PullWire: Decodable {
    let resync: Bool?
    let seq: Int64?
    let records: [BackendRecord]?
}
