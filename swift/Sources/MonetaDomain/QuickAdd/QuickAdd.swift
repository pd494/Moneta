public struct QuickAdd: Sendable {
    public enum Kind: Sendable, Hashable {
        case event(EventTime)
        case todo(due: TodoDue?, estimate: Duration?)
    }

    public struct Token: Sendable, Hashable {
        public enum Meaning: Sendable, Hashable {
            case todoMarker, date, time, length, allDay, repeats, location, guests, conference, calendar
        }

        public let range: Range<String.Index>
        public let meaning: Meaning
    }

    public let text: String
    public let title: String
    public let kind: Kind
    public let location: String?
    public let calendar: CalendarHint?
    public let recurrence: Recurrence?
    public let guests: [EmailAddress]
    public let conference: Conference?
    public let tokens: [Token]
    public let command: Command?
}
