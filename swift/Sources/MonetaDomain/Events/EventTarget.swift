public enum EditScope: String, Sendable, Hashable, Codable, CaseIterable { case this, thisAndFollowing, all }

public struct OccurrenceKey: Sendable, Hashable, Codable {
    public let series: EventID
    public let originalStart: OriginalStart

    public init(series: EventID, originalStart: OriginalStart) {
        self.series = series
        self.originalStart = originalStart
    }
}

public enum OccurrenceID: Sendable, Hashable, Codable {
    case event(EventID)
    case instance(OccurrenceKey)

    public func target(_ scope: EditScope) -> EventTarget {
        switch self {
        case .event(let id): .event(id)
        case .instance(let key): .occurrence(key, scope)
        }
    }
}

public enum EventTarget: Sendable, Hashable {
    case event(EventID)
    case occurrence(OccurrenceKey, EditScope)

    public var scope: EditScope? {
        switch self {
        case .event: nil
        case .occurrence(_, let scope): scope
        }
    }
}
