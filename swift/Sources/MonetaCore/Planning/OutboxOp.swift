enum OutboxOp: Sendable, Hashable, Codable {
    case provider(ProviderOp)
    case record(RecordPatch)

    var provider: ProviderOp? {
        if case .provider(let op) = self { op } else { nil }
    }

    var address: EventAddress? { provider?.address }

    var action: OutboxItem.Action {
        switch self {
        case .provider(let op): op.action
        case .record(let patch): patch.change == .delete ? .delete : .patch
        }
    }
}

extension Lane {
    static func record(_ key: RecordKey) -> Lane { Lane(rawValue: "\(key.kind.rawValue):\(key.id)") }
}
