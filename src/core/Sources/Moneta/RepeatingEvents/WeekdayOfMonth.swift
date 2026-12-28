import Foundation

public struct WeekdayOfMonth: Hashable, Sendable {
    private static let last = -1
    private static let weeks = [1: "first", 2: "second", 3: "third", 4: "fourth", 5: "fifth", last: "last"]

    public let rule: String
    public let name: String

    public var isLast: Bool { rule.hasPrefix("-") }

    public init?(rule: String) {
        guard let week = Int(rule.dropLast(2)).flatMap({ Self.weeks[$0] }), let day = weekdayCodes.firstIndex(of: String(rule.suffix(2))) else { return nil }
        self.rule = rule
        name = week + " " + Calendar.current.standaloneWeekdaySymbols[day]
    }

    public static func choices(for date: Date, in zone: TimeZone) -> [WeekdayOfMonth] {
        RepeatPreset.weekdaysOfMonth.filter { $0.suits(date, in: zone) }.compactMap { $0.weekday(of: date, in: zone) }
    }
}

extension RepeatPreset {
    public static let weekdaysOfMonth: [RepeatPreset] = [.monthlyWeekday, .monthlyLastWeekday]

    public func suits(_ start: Date, in zone: TimeZone) -> Bool {
        let calendar = Calendar.gregorian(zone)
        let day = calendar.component(.day, from: start)
        return switch self {
        case .monthlyWeekday: day <= 28
        case .monthlyLastWeekday: day + 7 > calendar.range(of: .day, in: .month, for: start)!.count
        default: true
        }
    }

    public func weekday(of start: Date, in zone: TimeZone) -> WeekdayOfMonth? {
        guard Self.weekdaysOfMonth.contains(self) else { return nil }
        return WeekdayOfMonth(rule: String(rule(starting: start, in: zone).split(separator: "=").last!))
    }
}
