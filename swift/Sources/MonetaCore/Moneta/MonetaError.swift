public enum MonetaError: Error, Sendable, Hashable {
    case eventNotFound(EventID)
    case calendarNotFound(CalendarID)
    case receiptNotFound(ReceiptID)
    case calendarIsReadOnly(CalendarID)
    case identityIsFixed
    case kindIsFixed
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
}

public enum UnsupportedFeature: String, Sendable, Hashable {
    case recurringEvents, todos, copyAndMove
}
