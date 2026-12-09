public enum Reminders: Sendable, Hashable, Codable {
    case calendarDefault
    case custom(ReminderSet)
}

public struct ReminderSet: Sendable, Hashable, Codable {
    public static let maximumCount = 5

    public let items: [Reminder]

    public init(_ items: [Reminder]) throws(DomainError) {
        guard items.count <= Self.maximumCount else { throw .tooManyReminders(items.count) }
        self.items = items
    }

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode([Reminder].self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(items)
    }
}

public struct Reminder: Sendable, Hashable, Codable {
    public enum Method: String, Sendable, Hashable, Codable, CaseIterable { case popup, email }

    public static let minutesRange = 0...40_320

    public let method: Method
    public let minutesBefore: Int

    public init(_ method: Method, minutesBefore: Int) throws(DomainError) {
        guard Self.minutesRange.contains(minutesBefore) else { throw .reminderOutOfRange(minutes: minutesBefore) }
        self.method = method
        self.minutesBefore = minutesBefore
    }

    private enum CodingKeys: CodingKey { case method, minutesBefore }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            container.decode(Method.self, forKey: .method),
            minutesBefore: container.decode(Int.self, forKey: .minutesBefore)
        )
    }
}
