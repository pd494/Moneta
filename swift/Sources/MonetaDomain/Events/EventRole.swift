public enum EventRole: Sendable, Hashable, Codable {
    case single
    case series(Recurrence)
    case exception(of: EventID, originalStart: OriginalStart)
}
