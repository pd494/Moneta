import Foundation

public struct TodoGuess: Sendable {
    public enum Part: String, Sendable, CaseIterable {
        case morning, afternoon, any
    }

    public static let minutes = 15...180

    let minutes: Int
    let part: Part

    public init(minutes: Int, part: String) {
        let kept = min(max(minutes, Self.minutes.lowerBound), Self.minutes.upperBound)
        self.minutes = (kept + 7) / 15 * 15
        self.part = Part(rawValue: part) ?? .any
    }
}

extension Todo {
    private static let daysToWaitForThePart = 3

    public func slot(in range: DateInterval, busy: [DateInterval], hours: WorkingHours, guess: TodoGuess?, zone: TimeZone) -> DateInterval? {
        let calendar = Calendar.gregorian(zone), today = calendar.startOfDay(for: range.start)
        let last = due.flatMap { due -> Date? in
            switch due {
            case .day: due.date(in: zone) < today ? nil : calendar.adding(days: 1, to: due.date(in: zone))
            case .at(let time): time <= range.start ? nil : time
            }
        }
        let minutes = estimateMinutes ?? guess?.minutes ?? blockMinutes, length = TimeInterval(minutes * 60)
        if minutes >= minutesPerDay {
            let day = last.map { calendar.startOfDay(for: $0 - 1) } ?? calendar.adding(days: 1, to: today)
            return DateInterval(start: day, end: calendar.adding(days: 1, to: day))
        }
        let end = min(range.end, last ?? range.end)
        guard end > range.start else { return nil }
        let gaps = hours.free(in: DateInterval(start: range.start, end: end), busy: busy, minutes: minutes, zone: zone)
        let days = Dictionary(grouping: gaps) { calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }.map { day, gaps -> [Date] in
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
            return gaps.flatMap { gap in [gap.start, max(gap.start, noon)].filter { $0 + length <= gap.end } }
        }
        let fitting = days.prefix(Self.daysToWaitForThePart).joined().first { start in
            switch guess?.part ?? .any {
            case .any: true
            case .morning: calendar.component(.hour, from: start) < 12
            case .afternoon: calendar.component(.hour, from: start) >= 12
            }
        }
        return (fitting ?? days.joined().first).map { DateInterval(start: $0, duration: length) }
    }
}

extension WorkingHours {
    fileprivate func free(in range: DateInterval, busy: [DateInterval], minutes: Int, zone: TimeZone) -> [FreeBusy.Interval] {
        let taken = busy.map { FreeBusy.Interval(start: $0.start, end: $0.end) }
        let weekdays = Set(days.compactMap { Weekday.allCases.indices.contains($0 - 1) ? Weekday.allCases[$0 - 1] : nil })
        return FindTime.freeSlots(from: range.start, to: range.end, busy: taken, length: minutes, hours: Hours(start: start, end: end), days: weekdays, zone: zone)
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
