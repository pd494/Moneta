public struct ImportedEvent: Sendable, Hashable {
    public let uid: String?
    public var draft: EventDraft
    public var status: EventStatus
    public var organizer: Person?
}

public struct SkippedEntry: Sendable, Hashable {
    public let position: Int
    public let reason: InterchangeError
}

public struct ImportReport: Sendable, Hashable {
    public static let maximumInputBytes = 1_048_576

    public let events: [ImportedEvent]
    public let skipped: [SkippedEntry]

    static func checkSize(_ text: String) throws(InterchangeError) {
        let bytes = text.utf8.count
        guard bytes <= maximumInputBytes else { throw .inputTooLarge(bytes: bytes, limit: maximumInputBytes) }
    }
}

func translating<Value>(_ body: () throws(DomainError) -> Value) throws(InterchangeError) -> Value {
    do throws(DomainError) { return try body() } catch { throw .domain(error) }
}
