import Foundation

public enum RepeatEnd: Codable, Hashable, Sendable {
    case never, on(DateComponents), after(Int)

    public init(rules: [String], in zone: TimeZone) {
        let parts = rules.first { $0.hasPrefix("RRULE:") }?.dropFirst("RRULE:".count).split(separator: ";") ?? []
        if let count = parts.first(where: { $0.hasPrefix("COUNT=") }).flatMap({ Int($0.dropFirst("COUNT=".count)) }) {
            self = .after(count)
        } else if let until = parts.first(where: { $0.hasPrefix("UNTIL=") }),
            let last = RepeatRules.dateLines("UNTIL", in: ["UNTIL:" + until.dropFirst("UNTIL=".count)], zone: zone).first {
            self = .day(of: last, in: zone)
        } else {
            self = .never
        }
    }

    public static func day(of date: Date, in zone: TimeZone) -> RepeatEnd {
        .on(Calendar.gregorian(zone).dateComponents([.year, .month, .day], from: date))
    }

    public static func removed(from rule: String) -> String {
        guard rule.hasPrefix("RRULE:") else { return rule }
        return "RRULE:" + rule.dropFirst("RRULE:".count).split(separator: ";")
            .filter { !$0.hasPrefix("COUNT=") && !$0.hasPrefix("UNTIL=") }
            .joined(separator: ";")
    }

    public func lastDay(in zone: TimeZone) -> Date? {
        guard case .on(let day) = self else { return nil }
        return Calendar.gregorian(zone).date(from: day)
    }
}
