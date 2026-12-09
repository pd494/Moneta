import Foundation

protocol CalendarProvider: Sendable {
    var account: AccountID { get }
    func calendars() async throws(ProviderError) -> [CalendarEntry]
    func changes(in calendar: CalendarID, after cursor: SyncCursor?) async throws(ProviderError) -> EventChanges
    func perform(_ op: ProviderOp) async throws(ProviderError) -> ProviderOutcome
    func sharing(of calendar: CalendarID) async throws(ProviderError) -> [AclRule]
    func freeBusy(_ query: FreeBusyQuery) async throws(ProviderError) -> [FreeBusyEntry]
    func settings() async throws(ProviderError) -> ProviderSettings
    func colors() async throws(ProviderError) -> ColorPalette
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
    case cancelled(OccurrenceKey, calendar: CalendarID)
    case calendars([CalendarEntry], account: AccountID)
}

enum ProviderError: Error, Sendable, Equatable {
    case alreadyExists
    case notFound
    case gone
    case cursorExpired
    case transient(String, retryAfter: TimeInterval? = nil)
    case rejected(String)
    case unauthorized(MonetaError)
    case unsupported(UnsupportedFeature)

    var message: String {
        switch self {
        case .alreadyExists: "The event already exists."
        case .notFound: "The event does not exist."
        case .gone: "The event was deleted."
        case .cursorExpired: "The sync cursor expired."
        case .transient(let message, _), .rejected(let message): message
        case .unauthorized(let error): error.localizedDescription
        case .unsupported(let feature): MonetaError.unsupported(feature).localizedDescription
        }
    }

    var monetaError: MonetaError {
        switch self {
        case .unauthorized(let error): error
        case .unsupported(let feature): .unsupported(feature)
        default: .provider(message)
        }
    }
}
