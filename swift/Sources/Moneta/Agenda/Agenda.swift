import Foundation

package enum AgendaView: String, CaseIterable {
    case day
    case threeDay = "3day"
    case week
    case month

    func days(around date: Date, in calendar: Calendar) -> [Date] {
        var first = calendar.startOfDay(for: date)
        var count = 1
        switch self {
        case .day:
            break
        case .threeDay:
            count = 3
        case .week:
            first = calendar.dateInterval(of: .weekOfYear, for: date)!.start
            count = 7
        case .month:
            let month = calendar.dateInterval(of: .month, for: date)!
            first = calendar.dateInterval(of: .weekOfYear, for: month.start)!.start
            let end = calendar.dateInterval(of: .weekOfYear, for: month.end - 1)!.end
            count = calendar.days(from: first, to: end)
        }
        var days: [Date] = []
        for offset in 0..<count {
            days.append(calendar.startOfDay(for: calendar.adding(days: offset, to: first)))
        }
        return days
    }
}

package struct AgendaDay: Encodable {
    package let date: String
    package let events: [Event]
}

extension Event {
    var inAllDayRow: Bool {
        start.isDay || end.instant(in: .gmt).timeIntervalSince(start.instant(in: .gmt)) >= 24 * 3600
    }
}

extension Moneta {
    package func agenda(_ view: AgendaView, around date: Date, in zone: TimeZone, showDeclined: Bool) async throws -> [AgendaDay] {
        var calendar = Calendar.gregorian(zone)
        let weekStart = try await google("GET", "users/me/settings/weekStart", as: Setting.self)
        calendar.firstWeekday = Int(weekStart.value)! + 1
        let days = view.days(around: date, in: calendar)
        let from = calendar.adding(days: -1, to: days[0])
        let to = calendar.adding(days: 2, to: days[days.count - 1])
        let found = try await events(in: [], from: from, to: to)
        return bucket(found, into: days, calendar, showDeclined: showDeclined)
    }
}

func bucket(_ events: [Event], into days: [Date], _ calendar: Calendar, showDeclined: Bool) -> [AgendaDay] {
    let zone = calendar.timeZone
    var shown: [Event] = []
    for event in events {
        let declined = event.attendees?.contains { $0.me == true && $0.responseStatus == .declined } ?? false
        if showDeclined || !declined { shown.append(event) }
    }
    shown.sort {
        ($0.inAllDayRow ? 0 : 1, $0.start.instant(in: zone), $0.end.instant(in: zone))
            < ($1.inAllDayRow ? 0 : 1, $1.start.instant(in: zone), $1.end.instant(in: zone))
    }
    var agenda: [AgendaDay] = []
    for day in days {
        let next = calendar.startOfDay(for: calendar.adding(days: 1, to: day))
        var covering: [Event] = []
        for event in shown {
            let start = event.start.instant(in: zone)
            let end = event.end.instant(in: zone)
            if start < next && (end > day || start >= day) { covering.append(event) }
        }
        agenda.append(AgendaDay(date: day.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day()), events: covering))
    }
    return agenda
}
