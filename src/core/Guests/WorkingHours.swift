import Foundation

public struct FreeDay: Sendable, Equatable {
    public let start: Date
    public let times: [DateInterval]
}

public struct WorkingHours: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public var days: [Int]

    public init(start: Int = 540, end: Int = 1020, days: [Int] = [2, 3, 4, 5, 6]) {
        self.start = start
        self.end = end
        self.days = days
    }

    public func free(in range: DateInterval, busy: [DateInterval], atLeast minutes: Int, zone: TimeZone) -> [FreeDay] {
        let taken = busy.map { FreeBusy.Interval(start: $0.start, end: $0.end) }
        let weekdays = Set(days.compactMap { Weekday.allCases.indices.contains($0 - 1) ? Weekday.allCases[$0 - 1] : nil })
        let gaps = FindTime.freeSlots(from: range.start, to: range.end, busy: taken, length: minutes, hours: Hours(start: start, end: end), days: weekdays, zone: zone)
        let calendar = Calendar.gregorian(zone)
        return Dictionary(grouping: gaps) { calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }
            .map { FreeDay(start: $0, times: $1.map { DateInterval(start: $0.start, end: $0.end) }) }
    }
}

extension Occurrences {
    public func busy(in range: DateInterval) -> [DateInterval] {
        occurrences(in: range).compactMap { occurrence in
            let event = event(occurrence)
            guard event.transparency != .free, !event.declined else { return nil }
            return DateInterval(start: occurrence.start, end: max(occurrence.start, occurrence.end))
        }
    }
}
