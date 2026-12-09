public enum DomainError: Error, Sendable, Hashable {
    case endNotAfterStart
    case tooManyReminders(Int)
    case reminderOutOfRange(minutes: Int)
    case tooManyAttachments(Int)
    case recurrenceWithoutDates
    case malformedRecurrence(line: String)
    case unsupportedRecurrencePart(String)
    case invalidRecurrenceValue(part: String, value: String)
    case recurrenceHasCountAndUntil
    case emptyCalendarName
    case emptyTitle
    case estimateOutOfRange(minutes: Int)
    case noFreeBusySubjects
    case invalidWorkingPeriod(start: Int, end: Int)
}
