import Foundation
import Moneta

extension EventStore.Sketch {
    private static let morning = 9

    var lastDay: Date { allDay ? Calendar.current.date(byAdding: .day, value: -1, to: end)! : end }

    mutating func move(to date: Date) {
        let calendar = Calendar.current
        let moved = allDay ? calendar.startOfDay(for: date) : date
        let length = calendar.dateComponents(allDay ? [.day] : [.second], from: start, to: end)
        end = calendar.date(byAdding: length, to: moved)!
        start = moved
    }

    mutating func keepWallTime(from zones: (start: TimeZone, end: TimeZone), to new: (start: TimeZone, end: TimeZone)) {
        let length = end.timeIntervalSince(start)
        start = start.keepingWallTime(from: zones.start, to: new.start)
        end = end.keepingWallTime(from: zones.end, to: new.end)
        if end <= start { end = start + length }
    }

    mutating func finish(at date: Date) {
        guard allDay else { return end = date > start ? date : start + 900 }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day!
        end = calendar.date(byAdding: .day, value: max(days, 0) + 1, to: start)!
    }

    @MainActor mutating func setAllDay(_ on: Bool, in zones: (start: TimeZone, end: TimeZone)) {
        guard on != allDay else { return }
        let calendar = Calendar.current
        allDay = on
        if on {
            timed = DateInterval(start: start, end: end)
            let last = (end - 1).keepingWallTime(from: zones.end, to: .current)
            start = calendar.startOfDay(for: start.keepingWallTime(from: zones.start, to: .current))
            finish(at: last)
        } else if let timed, calendar.isDate(timed.start.keepingWallTime(from: zones.start, to: .current), inSameDayAs: start) {
            (start, end) = (timed.start, timed.end)
        } else {
            start = calendar.date(bySettingHour: Self.morning, minute: 0, second: 0, of: start)!.keepingWallTime(from: .current, to: zones.start)
            end = start + preferences.eventLength
        }
    }

    @MainActor mutating func setLength(_ minutes: Int, in zones: (start: TimeZone, end: TimeZone)) {
        if minutes == LengthSetter.longest, !allDay {
            let before = DateInterval(start: start, end: end)
            end = start + 1
            setAllDay(true, in: zones)
            timed = before
        } else if minutes < LengthSetter.longest {
            setAllDay(false, in: zones)
            end = start + Double(minutes * 60)
        }
    }
}

extension Calendar {
    static func current(in zone: TimeZone) -> Calendar {
        var calendar = Calendar.current
        calendar.timeZone = zone
        return calendar
    }
}
