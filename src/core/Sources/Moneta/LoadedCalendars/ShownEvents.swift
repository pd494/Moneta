public struct ShownEvents: Codable, Equatable, Sendable {
    public var declined = true
    public var unanswered = true
    public var fromGmail = true

    public init() {}

    func includes(_ event: Event) -> Bool {
        switch event.myAnswer {
        case .declined where !declined, .needsAction where !unanswered: false
        default: fromGmail || event.eventType != .fromGmail
        }
    }
}
