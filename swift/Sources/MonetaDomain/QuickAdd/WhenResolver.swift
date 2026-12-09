import Foundation

struct WhenResolver {
    enum Resolution {
        case none
        case dateOnly(CivilDate)
        case days(DayRange)
        case timed(start: Date, end: Date?)
    }

    private static let searchYears = 8
    private static let searchMonths = 24

    private let now: Date
    private let wall: WallClock
    private let today: CivilDate

    init(now: Date, zone: TimeZone) {
        self.now = now
        wall = WallClock(zone: zone)
        today = WallClock.day(of: wall.floating(now))
    }

    func resolve(_ fields: WhenFields, repeatingOn weekdays: Set<Locale.Weekday>?) -> Resolution {
        if let seconds = fields.afterNow { return timed(start: now + seconds, fields: fields) }
        if let absolute = fields.absolute { return timed(start: absolute, fields: fields) }
        let clock = fields.start ?? (fields.day == .tonight ? Clock.evening : nil)
        if fields.allDay || fields.lastDay != nil {
            let first = day(fields.day, clock: nil, weekdays: weekdays)
            let lastExclusive = fields.lastDay.map { lastDay($0, after: first).adding(days: 1) } ?? first.adding(days: 1)
            guard let range = try? DayRange(first: first, endExclusive: lastExclusive) else { return .dateOnly(first) }
            return .days(range)
        }
        guard clock != nil || fields.day != nil || weekdays != nil else { return .none }
        let date = day(fields.day, clock: clock, weekdays: weekdays)
        guard let clock else { return .dateOnly(date) }
        return timed(start: instant(date, clock), fields: fields)
    }

    private func timed(start: Date, fields: WhenFields) -> Resolution {
        if let end = fields.end {
            let startDay = WallClock.day(of: wall.floating(start))
            let sameDay = instant(startDay, end)
            return .timed(start: start, end: sameDay > start ? sameDay : instant(startDay.adding(days: 1), end))
        }
        return .timed(start: start, end: fields.length.map { start + $0.timeInterval })
    }

    private func instant(_ day: CivilDate, _ clock: Clock) -> Date {
        wall.instant(of: day, hour: clock.hour, minute: clock.minute, second: 0)
    }

    private func day(_ reference: DayRef?, clock: Clock?, weekdays: Set<Locale.Weekday>?) -> CivilDate {
        switch reference {
        case .today?, .tonight?: today
        case .tomorrow?: today.adding(days: 1)
        case .daysAhead(let days)?: today.adding(days: days)
        case .civil(let day)?: day
        case .weekday(let weekday, let strictlyAfter)?:
            nextDay(on: [weekday], includingToday: !strictlyAfter, clock: strictlyAfter ? nil : clock)
        case .monthDay(let monthDay)?: nextOccurrence(of: monthDay)
        case .dayOfMonth(let day)?: nextDayOfMonth(day)
        case nil:
            nextDay(on: weekdays ?? Set(Locale.Weekday.sundayFirst), includingToday: true, clock: clock)
        }
    }

    private func nextDay(on weekdays: Set<Locale.Weekday>, includingToday: Bool, clock: Clock?) -> CivilDate {
        let candidates = (0...7).map { today.adding(days: $0) }
        return candidates.first { candidate in
            guard weekdays.contains(candidate.weekday) else { return false }
            guard candidate == today else { return true }
            guard includingToday else { return false }
            return clock.map { instant(today, $0) > now } ?? true
        } ?? today
    }

    private func nextOccurrence(of monthDay: MonthDay) -> CivilDate {
        let years = today.year...(today.year + Self.searchYears)
        return years.lazy
            .compactMap { CivilDate(year: $0, month: monthDay.month, day: monthDay.day) }
            .first { $0 >= today } ?? today
    }

    private func nextDayOfMonth(_ day: Int) -> CivilDate {
        let candidates = (0..<Self.searchMonths).lazy.compactMap { offset -> CivilDate? in
            let months = today.year * 12 + today.month - 1 + offset
            return CivilDate(year: months / 12, month: months % 12 + 1, day: day)
        }
        return candidates.first { $0 >= today } ?? today
    }

    private func lastDay(_ monthDay: MonthDay, after first: CivilDate) -> CivilDate {
        let years = first.year...(first.year + 1)
        return years.lazy
            .compactMap { CivilDate(year: $0, month: monthDay.month, day: monthDay.day) }
            .first { $0 > first } ?? first
    }
}

extension CivilDate {
    var weekday: Locale.Weekday {
        let epoch = CivilDate(year: 1970, month: 1, day: 1)
        let daysSinceThursday = epoch.map { $0.days(until: self) } ?? 0
        return Locale.Weekday.sundayFirst[((daysSinceThursday + 4) % 7 + 7) % 7]
    }
}
