public enum Command: Sendable {
    case event(EventCommand)
    case calendar(CalendarCommand)
    case todo(TodoCommand)
    case undo(ReceiptID)
}

public enum EventCommand: Sendable {
    case create(EventDraft)
    case edit(EventTarget, notify: GuestNotice = .externalOnly, @Sendable (inout Event) -> Void)
    case delete(EventTarget, notify: GuestNotice = .externalOnly)
    case respond(EventTarget, Response)
    case duplicate(EventID, into: CalendarID)
    case move(EventID, to: CalendarID, notify: GuestNotice = .externalOnly)
}

public enum TodoCommand: Sendable {
    case create(TodoDraft)
}
