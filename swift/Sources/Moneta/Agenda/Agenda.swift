import Foundation

package enum AgendaView: String, CaseIterable {
    case day
    case threeDay = "3day"
    case week
    case month

    func days(around date: Date, in calendar: Calendar) -> [Date] {
        let first: Date
        let count: Int
        switch self {
        case .day: (first, count) = (calendar.startOfDay(for: date), 1)
        case .threeDay: (first, count) = (calendar.startOfDay(for: date), 3)
        case .week: (first, count) = (calendar.dateInterval(of: .weekOfYear, for: date)!.start, 7)
        case .month:
            let month = calendar.dateInterval(of: .month, for: date)!
            first = calendar.dateInterval(of: .weekOfYear, for: month.start)!.start
            count = calendar.days(from: first, to: calendar.dateInterval(of: .weekOfYear, for: month.end - 1)!.end)
        }
        return (0..<count).map { calendar.startOfDay(for: calendar.adding(days: $0, to: first)) }
    }
}

package struct AgendaDay: Encodable {
    package let date: String
    package let events: [Event]
}

extension Moneta {
    package func agenda(_ view: AgendaView, around date: Date, in zone: TimeZone, showDeclined: Bool) async throws -> [AgendaDay] {
        let calendar = try await weekCalendar(in: zone)
        let days = view.days(around: date, in: calendar)
        let found = try await events(in: [], from: calendar.adding(days: -1, to: days[0]), to: calendar.adding(days: 2, to: days.last!))
        return bucket(found, into: days, calendar, showDeclined: showDeclined)
    }

    func weekCalendar(in zone: TimeZone) async throws -> Calendar {
        var calendar = Calendar.gregorian(zone)
        let weekStart = try await google("GET", "users/me/settings/weekStart", as: Setting.self)
        calendar.firstWeekday = Int(weekStart.value)! + 1
        return calendar
    }
}

func bucket(_ events: [Event], into days: [Date], _ calendar: Calendar, showDeclined: Bool) -> [AgendaDay] {
    let zone = calendar.timeZone
    let style = Date.ISO8601FormatStyle(timeZone: zone).year().month().day()
    func key(_ event: Event) -> (Int, Date, Date) {
        let start = event.start.instant(in: zone)
        let end = event.end.instant(in: zone)
        return (event.start.isDay || end.timeIntervalSince(start) >= 24 * 3600 ? 0 : 1, start, end)
    }
    let shown = events
        .filter { showDeclined || !$0.declined }
        .sorted { key($0) < key($1) }
    return days.map { day in
        let next = calendar.startOfDay(for: calendar.adding(days: 1, to: day))
        let covering = shown.filter {
            let start = $0.start.instant(in: zone)
            return start < next && ($0.end.instant(in: zone) > day || start >= day)
        }
        return AgendaDay(date: day.formatted(style), events: covering)
    }
}
