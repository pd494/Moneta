public enum CalendarCommand: Sendable {
    case create(CalendarDraft)
    case edit(CalendarID, @Sendable (inout CalendarEntry) -> Void)
    case delete(CalendarID)
    case clear(CalendarID)
    case subscribe(CalendarID)
    case unsubscribe(CalendarID)
    case share(CalendarID, AclScope, role: AccessRole)
    case unshare(CalendarID, AclScope)
    case transfer(CalendarID, to: EmailAddress)
}
