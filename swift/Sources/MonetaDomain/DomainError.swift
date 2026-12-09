public enum DomainError: Error, Sendable, Hashable {
    case endNotAfterStart
    case tooManyReminders(Int)
    case reminderOutOfRange(minutes: Int)
    case tooManyAttachments(Int)
    case recurrenceWithoutDates
}
