import Foundation

extension EventStore.Sketch {
    var lastDay: Date { allDay ? Calendar.current.date(byAdding: .day, value: -1, to: end)! : end }

    mutating func move(to date: Date) {
        let calendar = Calendar.current
        let moved = allDay ? calendar.startOfDay(for: date) : date
        let length = calendar.dateComponents(allDay ? [.day] : [.second], from: start, to: end)
        end = calendar.date(byAdding: length, to: moved)!
        start = moved
    }

    mutating func finish(at date: Date) {
        guard allDay else { return end = date > start ? date : start + 900 }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day!
        end = calendar.date(byAdding: .day, value: max(days, 0) + 1, to: start)!
    }
}

extension Calendar {
    static func current(in zone: TimeZone) -> Calendar {
        var calendar = Calendar.current
        calendar.timeZone = zone
        return calendar
    }
}
