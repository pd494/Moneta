import Foundation

public struct EventDrag: Sendable, Equatable {
    public enum Handle: Sendable {
        case move, start, end
    }

    public static let slot: TimeInterval = 900
    public static let created: TimeInterval = 3600

    public let start: Date
    public let end: Date
    public let handle: Handle
    private let held: Date

    public init(start: Date, end: Date, handle: Handle, at finger: Date) {
        self.start = start
        self.end = end
        self.handle = handle
        held = finger
    }

    private func followed(_ edge: Date, to finger: Date, in zone: TimeZone) -> Date {
        let clock = Placement(start: edge, zone: zone, allDay: false)
        let steps = (clock.wall(finger).timeIntervalSince(clock.wall(held)) / Self.slot).rounded()
        return clock.instant(clock.wall(edge) + steps * Self.slot)
    }

    private var length: TimeInterval { end.timeIntervalSince(start) }
    private var shortest: TimeInterval { min(Self.slot, length) }

    public func times(at finger: Date, on day: Date, calendar: Calendar) -> (start: Date, end: Date) {
        switch handle {
        case .move:
            let first = calendar.startOfDay(for: day)
            let next = calendar.date(byAdding: .day, value: 1, to: first)!
            let overnight = !calendar.isDate(start, inSameDayAs: end - 1)
            let earliest = overnight ? first - length + shortest : first
            let latest = overnight ? next - shortest : max(first, next - length)
            let moved = min(max(followed(start, to: finger, in: calendar.timeZone), earliest), latest)
            return (moved, moved + length)
        case .start:
            return (min(followed(start, to: finger, in: calendar.timeZone), end - shortest), end)
        case .end:
            return (start, max(followed(end, to: finger, in: calendar.timeZone), start + shortest))
        }
    }

    public static func held(at finger: Date, calendar: Calendar, length: TimeInterval = created) -> (start: Date, end: Date) {
        let first = calendar.startOfDay(for: finger)
        let last = max(first, calendar.date(byAdding: .day, value: 1, to: first)! - length)
        let start = min(snapped(finger, calendar: calendar, rule: .down), last)
        return (start, start + length)
    }

    public static func swept(from anchor: Date, to finger: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let reached = snapped(finger, calendar: calendar)
        if finger >= anchor { return (anchor, max(reached, anchor + slot)) }
        return (min(reached, anchor), anchor + slot)
    }

    public static func time(on day: Date, hour: Double, calendar: Calendar) -> Date {
        let first = calendar.startOfDay(for: day)
        let minutes = Int((min(max(hour, 0), 24) * 60).rounded())
        guard minutes < 24 * 60 else { return calendar.date(byAdding: .day, value: 1, to: first)! }
        return calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: first, matchingPolicy: .nextTime)!
    }

    public static func snapped(_ date: Date, calendar: Calendar, rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Date {
        let first = calendar.startOfDay(for: date)
        return first + (date.timeIntervalSince(first) / slot).rounded(rule) * slot
    }
}
