import Foundation

package struct FreeBusy: Codable {
    package struct Interval: Codable {
        package let start: Date
        package let end: Date
    }

    package struct Failure: Codable {
        package let reason: String
    }

    package struct Entry: Codable {
        package let busy: [Interval]
        package let errors: [Failure]?
    }

    package struct Group: Codable {
        package let errors: [Failure]?
    }

    package let calendars: [String: Entry]
    package let groups: [String: Group]?
}

extension Moneta {
    package func freeBusy(of calendars: [String], from start: Date, to end: Date) async throws -> FreeBusy {
        let items = calendars.map { JSON.object(["id": .string($0)]) }
        let body: JSON = ["timeMin": .string(start.formatted(.iso8601)), "timeMax": .string(end.formatted(.iso8601)), "items": .array(items)]
        return try await google("POST", "freeBusy", body: body, as: FreeBusy.self)
    }
}

extension Date {
    package func formatted(in zone: TimeZone) -> String {
        formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }
}

package enum Weekday: CaseIterable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday

    package init?(argument: String) {
        let name = argument.lowercased()
        guard name.count >= 3, let day = Self.allCases.first(where: { "\($0)".hasPrefix(name) }) else { return nil }
        self = day
    }
}

package struct Hours {
    package static let workday = Hours(start: 540, end: 1020)

    package let start: Int
    package let end: Int
}

extension Hours {
    package init?(argument: String) {
        let times = argument.split(separator: "-", omittingEmptySubsequences: false).map { text -> Int? in
            let clock = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard clock.count == 2, let hour = clock[0], let minute = clock[1], (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
            return hour * 60 + minute
        }
        guard times.count == 2, let start = times[0], let end = times[1] else { return nil }
        self.init(start: start, end: end)
    }
}

package struct FreeTimes: Encodable {
    package let slots: [FreeBusy.Interval]
    package let unknown: [String: String]
}

extension Moneta {
    package func findTime(
        of calendars: [String], from start: Date, to end: Date, length: Int, hours: Hours, days: Set<Weekday>, in zone: TimeZone
    ) async throws -> FreeTimes {
        var busy: [FreeBusy.Interval] = []
        var unknown: [String: String] = [:]
        var readable = false
        let reply = try await freeBusy(of: calendars, from: start, to: end)
        for (id, entry) in reply.calendars {
            if let failure = entry.errors?.first {
                unknown[id] = failure.reason
            } else {
                busy += entry.busy
                readable = true
            }
        }
        for (id, group) in reply.groups ?? [:] {
            if let failure = group.errors?.first { unknown[id] = failure.reason }
        }
        if !readable { return FreeTimes(slots: [], unknown: unknown) }
        return FreeTimes(slots: freeSlots(from: start, to: end, busy: busy, length: length, hours: hours, days: days, zone: zone), unknown: unknown)
    }
}

func freeSlots(
    from start: Date, to end: Date, busy: [FreeBusy.Interval], length: Int, hours: Hours, days: Set<Weekday>, zone: TimeZone
) -> [FreeBusy.Interval] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let busy = busy.sorted { $0.start < $1.start }
    let wraps = hours.end <= hours.start
    var gaps: [FreeBusy.Interval] = []

    func add(_ start: Date, _ end: Date) {
        if let last = gaps.last, last.end == start {
            gaps[gaps.count - 1] = .init(start: last.start, end: end)
        } else {
            gaps.append(.init(start: start, end: end))
        }
    }

    func clock(_ minutes: Int, on day: Date) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day, matchingPolicy: .nextTime)!
    }

    var day = calendar.startOfDay(for: start)
    if wraps { day = calendar.date(byAdding: .day, value: -1, to: day)! }
    while day < end {
        let next = calendar.date(byAdding: .day, value: 1, to: day)!
        if days.contains(Weekday.allCases[calendar.component(.weekday, from: day) - 1]) {
            let open = max(clock(hours.start, on: day), start)
            let close = min(clock(hours.end, on: wraps ? next : day), end)
            var cursor = open
            for interval in busy where interval.end > cursor && interval.start < close {
                if interval.start > cursor { add(cursor, interval.start) }
                cursor = interval.end
            }
            if close > cursor { add(cursor, close) }
        }
        day = next
    }
    var slots: [FreeBusy.Interval] = []
    for gap in gaps {
        let aligned = Date(timeIntervalSince1970: (gap.start.timeIntervalSince1970 / 900).rounded(.up) * 900)
        if gap.end.timeIntervalSince(aligned) >= Double(length) * 60 { slots.append(.init(start: aligned, end: gap.end)) }
    }
    return slots
}
