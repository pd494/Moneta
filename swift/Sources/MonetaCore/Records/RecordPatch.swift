typealias RecordBody = [String: JSONValue]

enum RecordKind: String, Sendable, Hashable, Codable {
    case todo, list, todoOccurrence, settings
}

struct RecordKey: Sendable, Hashable, Codable {
    let kind: RecordKind
    let id: String

    static func todo(_ id: TodoID) -> RecordKey { RecordKey(kind: .todo, id: id.rawValue) }
    static func list(_ id: TodoListID) -> RecordKey { RecordKey(kind: .list, id: id.rawValue) }
}

struct RecordPatch: Sendable, Hashable, Codable {
    enum Change: Sendable, Hashable {
        case set(RecordBody)
        case delete
    }

    let patchID: String
    let record: RecordKey
    let change: Change

    init(patchID: String, record: RecordKey, change: Change) {
        self.patchID = patchID
        self.record = record
        self.change = change
    }

    private enum CodingKeys: String, CodingKey { case patchId, kind, id, set, delete }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        patchID = try container.decode(String.self, forKey: .patchId)
        record = try RecordKey(kind: container.decode(RecordKind.self, forKey: .kind), id: container.decode(String.self, forKey: .id))
        change = try container.decodeIfPresent(Bool.self, forKey: .delete) == true
            ? .delete
            : .set(container.decode(RecordBody.self, forKey: .set))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(patchID, forKey: .patchId)
        try container.encode(record.kind, forKey: .kind)
        try container.encode(record.id, forKey: .id)
        switch change {
        case .set(let fields): try container.encode(fields, forKey: .set)
        case .delete: try container.encode(true, forKey: .delete)
        }
    }
}
