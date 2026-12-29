import Foundation

extension Repeat {
    private static let units: [(Calendar.RecurrenceRule.Frequency, String)] = [(.daily, "DAILY"), (.weekly, "WEEKLY"), (.monthly, "MONTHLY"), (.yearly, "YEARLY")]
    private static let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

    public init?(_ spoken: Calendar.RecurrenceRule) {
        let codes = spoken.weekdays.compactMap(Self.code)
        guard var unit = Self.units.first(where: { $0.0 == spoken.frequency })?.1, codes.count == spoken.weekdays.count,
              spoken.setPositions.isEmpty, spoken.daysOfTheYear.isEmpty, spoken.weeks.isEmpty else { return nil }
        var monthDays = spoken.daysOfTheMonth
        if unit == "YEARLY" {
            guard spoken.months.count <= 1, monthDays.count <= 1, codes.isEmpty else { return nil }
            monthDays = []
        } else if !spoken.months.isEmpty || monthDays.count > 1 || !monthDays.isEmpty && unit != "MONTHLY" {
            return nil
        }
        if unit == "DAILY", !codes.isEmpty {
            guard spoken.interval == 1 else { return nil }
            unit = "WEEKLY"
        }
        var parts = ["FREQ=\(unit)"]
        if spoken.interval > 1 { parts.append("INTERVAL=\(spoken.interval)") }
        if !codes.isEmpty { parts.append("BYDAY=" + codes.joined(separator: ",")) }
        if let day = monthDays.first { parts.append("BYMONTHDAY=\(day)") }
        self.init(rule: parts.joined(separator: ";"))
    }

    public func spoken(in calendar: Calendar, until end: RepeatEnd = .never) -> Calendar.RecurrenceRule? {
        let fields = fields
        guard let unit = Self.units.first(where: { $0.1 == fields["FREQ"] })?.0 else { return nil }
        let last: Calendar.RecurrenceRule.End = switch end {
        case .never: .never
        case .after(let count): .afterOccurrences(count)
        case .on: end.lastDay(in: calendar.timeZone).map { .afterDate($0) } ?? .never
        }
        let days = (fields["BYDAY"] ?? "").split(separator: ",").compactMap { Self.day(String($0)) }
        let monthDays = (fields["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }
        return Calendar.RecurrenceRule(calendar: calendar, frequency: unit, interval: fields["INTERVAL"].flatMap { Int($0) } ?? 1, end: last, daysOfTheMonth: monthDays, weekdays: days)
    }

    private static func code(_ day: Calendar.RecurrenceRule.Weekday) -> String? {
        func name(_ weekday: Locale.Weekday) -> String? { weekdays.firstIndex(of: weekday).map { weekdayCodes[$0] } }
        return switch day {
        case .every(let weekday): name(weekday)
        case .nth(let place, let weekday): name(weekday).map { "\(place)" + $0 }
        @unknown default: nil
        }
    }

    private static func day(_ code: String) -> Calendar.RecurrenceRule.Weekday? {
        guard let weekday = weekdayCodes.firstIndex(of: String(code.suffix(2))).map({ weekdays[$0] }) else { return nil }
        return Int(code.dropLast(2)).map { .nth($0, weekday) } ?? .every(weekday)
    }
}

extension RepeatEnd {
    public init(_ spoken: Calendar.RecurrenceRule.End, in zone: TimeZone) {
        self = if let count = spoken.occurrences { .after(count) } else if let last = spoken.date { .day(of: last, in: zone) } else { .never }
    }
}

extension EventEdit {
    public mutating func follow(_ spoken: Calendar.RecurrenceRule, in zone: TimeZone) -> Bool {
        guard let repeating = Repeat(spoken) else { return false }
        recurrence = ["RRULE:" + repeating.rule]
        ends = RepeatEnd(spoken.end, in: zone)
        return true
    }
}

extension Due {
    public init?(_ spoken: DateComponents, in zone: TimeZone) {
        var spoken = spoken
        spoken.calendar = nil
        if spoken.hour == nil { spoken.timeZone = nil }
        let calendar = Calendar.gregorian(spoken.timeZone ?? zone)
        guard let date = calendar.date(from: spoken) else { return nil }
        self = spoken.hour == nil ? .day(calendar.dateComponents([.year, .month, .day], from: date)) : .at(date)
    }

    public func spoken(in zone: TimeZone) -> DateComponents {
        switch self {
        case .day(let day): day
        case .at(let date): Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        }
    }
}
