import Foundation

public enum ClockFormat: String, Sendable, Hashable { case twelveHour, twentyFourHour }

public struct WorkingPeriod: Sendable, Hashable {
    public static let minutesInDay = 1_440

    public let day: Locale.Weekday
    public let startMinute: Int
    public let endMinute: Int

    public init(day: Locale.Weekday, startMinute: Int, endMinute: Int) throws(DomainError) {
        guard (0...Self.minutesInDay).contains(endMinute), (0..<endMinute).contains(startMinute) else {
            throw .invalidWorkingPeriod(start: startMinute, end: endMinute)
        }
        self.day = day
        self.startMinute = startMinute
        self.endMinute = endMinute
    }
}

public struct WorkingHours: Sendable, Hashable {
    public let periods: [WorkingPeriod]

    public init?(_ periods: [WorkingPeriod]) {
        guard !periods.isEmpty else { return nil }
        self.periods = periods
    }
}

public struct ProviderSettings: Sendable, Hashable {
    public let timeZone: TimeZone
    public let weekStart: Locale.Weekday
    public let defaultEventLength: TimeInterval
    public let clock: ClockFormat
    public let workingHours: WorkingHours?

    public init(
        timeZone: TimeZone, weekStart: Locale.Weekday, defaultEventLength: TimeInterval, clock: ClockFormat, workingHours: WorkingHours?
    ) {
        self.timeZone = timeZone
        self.weekStart = weekStart
        self.defaultEventLength = defaultEventLength
        self.clock = clock
        self.workingHours = workingHours
    }
}
