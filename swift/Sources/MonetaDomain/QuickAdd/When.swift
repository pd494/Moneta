import Foundation

public enum When: Sendable, Hashable {
    case day(CivilDate)
    case instant(Date)

    public static func parse(_ text: String, now: Date, zone: TimeZone) -> When? {
        var scan = TextScan(text)
        let fields = WhenGrammar.scan(&scan)
        guard scan.isFullyConsumed, fields.isSinglePoint else { return nil }
        switch WhenResolver(now: now, zone: zone).resolve(fields, repeatingOn: nil) {
        case .timed(let start, _): return .instant(start)
        case .dateOnly(let day): return .day(day)
        case .days, .none: return nil
        }
    }

    public var due: TodoDue {
        switch self {
        case .day(let day): .day(day)
        case .instant(let instant): .at(instant)
        }
    }

    public func eventTime(length: Duration, zone: TimeZone) -> EventTime {
        switch self {
        case .day(let day):
            return .allDay(DayRange(day: day))
        case .instant(let start):
            let end = start + max(length.timeInterval, 1)
            guard let range = try? TimedRange(start: start, end: end, zone: zone) else {
                preconditionFailure("end is after start by construction")
            }
            return .timed(range)
        }
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
