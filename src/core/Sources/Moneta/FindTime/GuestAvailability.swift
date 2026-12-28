import Foundation

public struct GuestAvailability: Sendable, Equatable {
    public struct Day: Sendable, Equatable {
        public let start: Date
        public let times: [DateInterval]
    }

    public struct Verdict: Sendable, Equatable {
        public let busy: String?
        public let unknown: String?
        let othersFree: Bool

        public var text: String {
            guard let unknown else { return busy ?? "Everyone is free" }
            return [busy, unknown, othersFree ? "Everyone else is free" : nil].compactMap(\.self).joined(separator: ". ")
        }
    }

    private static let timesPerDay = 3
    private static let workdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]

    public let guests: [String]
    public let range: DateInterval
    private var busy: [String: [DateInterval]]

    public init(of guests: [String], in range: DateInterval, busy: [String: [DateInterval]]) {
        self.guests = guests
        self.range = range
        self.busy = busy
    }

    init(of guests: [String], in range: DateInterval, replies: [FreeBusy]) {
        var busy: [String: [DateInterval]] = [:]
        for (email, entry) in replies.flatMap(\.calendars) where entry.errors?.isEmpty != false {
            busy[email.lowercased()] = entry.busy.map { DateInterval(start: $0.start, end: $0.end) }
        }
        self.init(of: guests, in: range, busy: busy)
    }

    public func freeing(_ event: DateInterval, for attending: Set<String>) -> GuestAvailability {
        var freed = self
        for guest in attending {
            freed.busy[guest] = busy[guest]?.flatMap { time in
                guard time.start < event.end, event.start < time.end else { return [time] }
                return [(time.start, event.start), (event.end, time.end)].filter { $0 < $1 }.map { DateInterval(start: $0, end: $1) }
            }
        }
        return freed
    }

    public func verdict(on time: DateInterval, mine: [DateInterval], name: (String) -> String) -> Verdict {
        func blocks(_ times: [DateInterval]) -> Bool { times.contains { $0.start < time.end && time.start < $0.end } }
        let meBusy = blocks(mine)
        let busyGuests = guests.filter { blocks(busy[$0] ?? []) }
        return Verdict(
            busy: Self.busyText(me: meBusy, guests: busyGuests.map(name)), unknown: unknown(name: name),
            othersFree: !meBusy && busyGuests.isEmpty && guests.contains { busy[$0] != nil })
    }

    public func unknown(name: (String) -> String) -> String? {
        let names = guests.filter { busy[$0] == nil }.map(name)
        guard let last = names.last else { return nil }
        if names.count == 1 { return "Can't see \(last)'s calendar" }
        return "Can't see calendars for \(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    public func openings(for length: TimeInterval, near chosen: Date, after now: Date, mine: [DateInterval], in zone: TimeZone) -> [Day] {
        let calendar = Calendar.gregorian(zone)
        let taken = (busy.values.flatMap(\.self) + mine).map { FreeBusy.Interval(start: $0.start, end: $0.end) }
        let gaps = FindTime.freeSlots(
            from: max(range.start, now), to: range.end, busy: taken, length: Int((length / 60).rounded(.up)), hours: .workday, days: Self.workdays, zone: zone)
        let clock = calendar.dateComponents([.hour, .minute], from: chosen)
        return Dictionary(grouping: gaps) { calendar.startOfDay(for: $0.start) }.sorted { $0.key < $1.key }.map { day, gaps in
            let wanted = calendar.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day, matchingPolicy: .nextTime)!
            let starts = gaps.flatMap { stride(from: $0.start, through: $0.end - length, by: EventDrag.slot) }
            var times: [DateInterval] = []
            for start in starts.sorted(by: { (abs($0.timeIntervalSince(wanted)), $0) < (abs($1.timeIntervalSince(wanted)), $1) }) {
                if times.count == Self.timesPerDay { break }
                if times.allSatisfy({ start >= $0.end || start + length <= $0.start }) { times.append(DateInterval(start: start, duration: length)) }
            }
            return Day(start: day, times: times)
        }
    }

    private static func busyText(me: Bool, guests: [String]) -> String? {
        let names = (me ? ["You"] : []) + guests
        switch names.count {
        case 0: return nil
        case 1: return me ? "You're busy" : "\(names[0]) is busy"
        case 2: return "\(names[0]) and \(names[1]) are busy"
        default: return "\(names[0]) and \(names.count - 1) others are busy"
        }
    }
}

extension Occurrences {
    public func busy(in range: DateInterval, except id: String, skipping calendars: Set<String>) -> [DateInterval] {
        occurrences(in: range).compactMap { occurrence in
            let event = event(occurrence)
            guard event.id != id, event.transparency != .free, !event.declined, !calendars.contains(event.calendar?.lowercased() ?? "") else { return nil }
            return DateInterval(start: occurrence.start, end: max(occurrence.start, occurrence.end))
        }
    }
}
