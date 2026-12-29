import Foundation

extension Repeat {
    private static let units: [(Calendar.RecurrenceRule.Frequency, String)] = [(.daily, "DAILY"), (.weekly, "WEEKLY"), (.monthly, "MONTHLY"), (.yearly, "YEARLY")]
    private static let weekdays: [(Locale.Weekday, String)] = [
        (.monday, "MO"), (.tuesday, "TU"), (.wednesday, "WE"), (.thursday, "TH"), (.friday, "FR"), (.saturday, "SA"), (.sunday, "SU"),
    ]

    public init?(_ spoken: Calendar.RecurrenceRule) {
        guard let unit = Self.units.first(where: { $0.0 == spoken.frequency })?.1 else { return nil }
        var parts = ["FREQ=\(unit)"]
        if spoken.interval > 1 { parts.append("INTERVAL=\(spoken.interval)") }
        let days = spoken.weekdays.map(Self.code)
        if !days.isEmpty { parts.append("BYDAY=" + days.joined(separator: ",")) }
        if !spoken.daysOfTheMonth.isEmpty { parts.append("BYMONTHDAY=" + spoken.daysOfTheMonth.map(String.init).joined(separator: ",")) }
        self.init(rule: parts.joined(separator: ";"))
    }

    public func spoken(in calendar: Calendar) -> Calendar.RecurrenceRule? {
        let fields = Dictionary(rule.split(separator: ";").compactMap { part in
            let pair = part.split(separator: "=", maxSplits: 1)
            return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
        }) { $1 }
        guard let unit = Self.units.first(where: { $0.1 == fields["FREQ"] })?.0 else { return nil }
        let days = (fields["BYDAY"] ?? "").split(separator: ",").compactMap { Self.day(String($0)) }
        let monthDays = (fields["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }
        return Calendar.RecurrenceRule(calendar: calendar, frequency: unit, interval: fields["INTERVAL"].flatMap { Int($0) } ?? 1, daysOfTheMonth: monthDays, weekdays: days)
    }

    private static func code(_ day: Calendar.RecurrenceRule.Weekday) -> String {
        func name(_ weekday: Locale.Weekday) -> String { weekdays.first { $0.0 == weekday }?.1 ?? "MO" }
        return switch day {
        case .every(let weekday): name(weekday)
        case .nth(let place, let weekday): "\(place)" + name(weekday)
        }
    }

    private static func day(_ code: String) -> Calendar.RecurrenceRule.Weekday? {
        guard let weekday = weekdays.first(where: { $0.1 == code.suffix(2) })?.0 else { return nil }
        return Int(code.dropLast(2)).map { .nth($0, weekday) } ?? .every(weekday)
    }
}

extension RepeatEnd {
    public init(_ spoken: Calendar.RecurrenceRule.End, in zone: TimeZone) {
        self = if let count = spoken.occurrences { .after(count) } else if let last = spoken.date { .day(of: last, in: zone) } else { .never }
    }
}

extension Due {
    public init?(_ spoken: DateComponents, in zone: TimeZone) {
        var calendar = Calendar.gregorian(spoken.timeZone ?? zone)
        if spoken.hour == nil { calendar.timeZone = zone }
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
