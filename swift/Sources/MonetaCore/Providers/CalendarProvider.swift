protocol CalendarProvider: Sendable {
    var account: AccountID { get }
    func calendars() async throws(ProviderError) -> [CalendarEntry]
    func changes(in calendar: CalendarID, after cursor: SyncCursor?) async throws(ProviderError) -> EventChanges
    func perform(_ op: ProviderOp) async throws(ProviderError) -> ProviderOutcome
}

struct SyncCursor: Sendable, Hashable, Codable {
    let rawValue: String
}

struct EventChanges: Sendable {
    enum Change: Sendable, Hashable {
        case upsert(Event, remoteID: String)
        case removal(EventID)
        case cancelledOccurrence(OccurrenceKey)
    }

    let changes: [Change]
    let cursor: SyncCursor
    let isFullResync: Bool
}

enum ProviderOutcome: Sendable {
    case event(Event, remoteID: String)
    case removed(EventID)
}

enum ProviderError: Error, Sendable, Equatable {
    case alreadyExists
    case notFound
    case gone
    case cursorExpired
    case transient(String)
    case rejected(String)
}
