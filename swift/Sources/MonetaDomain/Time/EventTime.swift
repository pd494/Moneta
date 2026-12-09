import Foundation

public enum EventTime: Sendable, Hashable, Codable {
    case allDay(DayRange)
    case timed(TimedRange)
}

public enum OriginalStart: Sendable, Hashable, Codable {
    case day(CivilDate)
    case instant(Date)
}
