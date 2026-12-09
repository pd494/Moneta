public enum InterchangeError: Error, Sendable, Hashable {
    case inputTooLarge(bytes: Int, limit: Int)
    case notACalendar
    case unterminatedComponent(String)
    case malformedLine(String)
    case missingHeader(String)
    case unterminatedQuote(row: Int)
    case recurrenceOverride
    case cancelled
    case missingField(String)
    case invalidValue(field: String, value: String)
    case unknownTimeZone(String)
    case domain(DomainError)
}
