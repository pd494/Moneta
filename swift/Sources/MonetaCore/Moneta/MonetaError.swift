import Foundation

public enum MonetaError: Error, Sendable, Hashable {
    case eventNotFound(EventID)
    case eventAlreadyExists(EventID)
    case occurrenceNotFound(OccurrenceKey)
    case scopeNotPossible(EditScope)
    case calendarNotFound(CalendarID)
    case receiptNotFound(ReceiptID)
    case calendarIsReadOnly(CalendarID)
    case calendarNeedsOwner(CalendarID)
    case calendarIsOwned(CalendarID)
    case primaryCalendarIsFixed(CalendarID)
    case clearNeedsPrimaryCalendar(CalendarID)
    case invalidCalendar(DomainError)
    case roleNotAllowed(AclScope, AccessRole)
    case identityIsFixed
    case kindIsFixed
    case kindCannotMoveOrCopy(EventKind.Name)
    case fieldNotEditable(EventField, EventKind.Name)
    case kindCannotBeCreated(EventKind.Name)
    case kindRejectsTime(EventKind.Name)
    case specialKindNeedsPrimaryCalendar(EventKind.Name)
    case tooManyGuests(Int)
    case notAnAttendee(EventID)
    case unsupported(UnsupportedFeature)
    case noFailedOp(OutboxItem.ID)
    case provider(String)
    case storage(String)
    case signedOut
    case accountNeedsReauth(AccountID)
    case accountNotFound(AccountID)
    case authorizationFailed(String)
    case backend(String)
}

extension MonetaError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .eventAlreadyExists(let id): "An event with the id \(id) already exists."
        case .signedOut: "Run moneta auth login first."
        case .accountNeedsReauth(let id): "Account \(id) needs to sign in again."
        case .accountNotFound(let id): "No account has the id \(id)."
        case .authorizationFailed(let reason): "Sign-in did not finish: \(reason)"
        case .backend(let message): "The backend failed: \(message)"
        case .unsupported(.accounts): "Accounts need a backend."
        case .unsupported(.calendarManagement): "Moneta cannot change Google calendars or their sharing yet."
        case .unsupported(.microsoftCalendars): "Microsoft calendars are not available yet. Sign in with Google to sync a calendar."
        case .provider(let message): message
        default: nil
        }
    }
}

public enum UnsupportedFeature: String, Sendable, Hashable {
    case recurringEvents, todos, accounts, calendarManagement, microsoftCalendars
}
