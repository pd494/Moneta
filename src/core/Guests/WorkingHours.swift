import Foundation

public struct WorkingHours: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public var days: [Int]

    public init(start: Int = 540, end: Int = 1020, days: [Int] = [2, 3, 4, 5, 6]) {
        self.start = start
        self.end = end
        self.days = days
    }

    var hours: Hours { Hours(start: start, end: end) }
    var weekdays: Set<Weekday> { Set(days.compactMap { Weekday.allCases.indices.contains($0 - 1) ? Weekday.allCases[$0 - 1] : nil }) }

    public func free(in range: DateInterval, busy: [DateInterval], atLeast minutes: Int, zone: TimeZone) -> [GuestAvailability.Day] {
        gapsByDay(from: range.start, to: range.end, busy: busy, atLeast: minutes, zone: zone)
            .map { GuestAvailability.Day(start: $0, times: $1.map { DateInterval(start: $0.start, end: $0.end) }) }
    }

    func gapsByDay(from: Date, to: Date, busy: [DateInterval], atLeast minutes: Int, zone: TimeZone) -> [(key: Date, value: [FreeBusy.Interval])] {
        let taken = busy.map { FreeBusy.Interval(start: $0.start, end: $0.end) }
        let gaps = FindTime.freeSlots(from: from, to: to, busy: taken, length: minutes, hours: hours, days: weekdays, zone: zone)
        let calendar = Calendar.gregorian(zone)
        return Dictionary(grouping: gaps) { calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }
    }
}
