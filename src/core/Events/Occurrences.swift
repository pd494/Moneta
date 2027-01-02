import Foundation
import Synchronization

public final class Occurrences: Sendable {
    public struct Occurrence: Sendable, Hashable {
        public let start, end: Date
        public let item: Int
    }

    typealias Slots = @Sendable (_ from: Date, _ through: Date) -> [Date]

    private struct Series {
        let item: Int
        let slots: Slots
        let skipped: Set<Date>
        let first: Date
        let end: Date
        let length: TimeInterval
        let days: Int?
    }

    private static let chunkLength: TimeInterval = 2_419_200
    private static let searchReach = [40, 400, 4_000]
    private let zone: TimeZone
    private let items: [Event]
    private let singles: [Int: [Occurrence]]
    private let series: [Series]
    private let memo = Mutex<(chunks: [Int: [Occurrence]], warming: (range: ClosedRange<Int>, task: Task<Void, Never>)?)>(([:], nil))

    public init(_ items: [Event], zone: TimeZone) {
        func key(_ calendar: String?, _ id: String) -> String { "\(calendar ?? "")\n\(id)" }
        var masters: [String: Int] = [:]
        for (index, item) in items.enumerated() where item.status != "cancelled" && item.recurrence?.isEmpty == false {
            masters[key(item.calendar, item.id)] = index
        }
        var skipped: [Int: Set<Date>] = [:]
        var singles: [Int: [Occurrence]] = [:]
        for (index, item) in items.enumerated() where item.recurrence?.isEmpty != false {
            if let master = item.recurringEventId, let series = masters[key(item.calendar, master)], let original = item.originalStartTime {
                skipped[series, default: []].insert(original.instant(in: items[series].start.zone ?? zone))
            }
            guard item.status != "cancelled" else { continue }
            let occurrence = Occurrence(start: item.start.instant(in: zone), end: item.end.instant(in: zone), item: index)
            for chunk in Self.chunks(occurrence.start, occurrence.end) {
                singles[chunk, default: []].append(occurrence)
            }
        }
        self.zone = zone
        self.items = items
        self.singles = singles
        series = masters.values.map { index in
            let event = items[index]
            let placement = Placement(start: event.start.instant(in: zone), zone: event.start.zone ?? zone, allDay: event.start.isDay)
            let rules = RepeatRules(lines: event.recurrence ?? [], placement: placement).countedAsUntil()
            let excluded = RepeatRules.dateLines("EXDATE", in: rules.lines, zone: placement.zone)
            let length = event.end.instant(in: zone).timeIntervalSince(placement.start)
            return Series(
                item: index, slots: Self.compile(rules) ?? { Array(rules.occurrences(from: $0, through: $1)) },
                skipped: skipped[index, default: []].union(excluded), first: rules.first, end: rules.end,
                length: length, days: placement.allDay ? Int((length / 86_400).rounded()) : nil)
        }
    }

    public func occurrences(in interval: DateInterval) -> [Occurrence] {
        let chunks = Self.chunks(interval.start, interval.end)
        var result: [Occurrence] = []
        for chunk in chunks {
            for occurrence in chunked(chunk) {
                if occurrence.start >= interval.end { break }
                guard Self.overlaps(occurrence, interval.start, interval.end) else { continue }
                if chunk == chunks.lowerBound || occurrence.start >= Self.start(of: chunk) { result.append(occurrence) }
            }
        }
        return result
    }

    public func items(in interval: DateInterval) -> [Event] {
        func key(_ calendar: String?, _ id: String) -> [String] { [calendar ?? "", id] }
        let shown = Set(occurrences(in: interval).map(\.item))
        let repeating = Set(shown.filter { items[$0].recurrence?.isEmpty == false }.map { key(items[$0].calendar, items[$0].id) })
        return items.indices.filter { index in
            let item = items[index]
            guard !shown.contains(index) else { return true }
            guard let series = item.recurringEventId, repeating.contains(key(item.calendar, series)), let slot = item.originalStartTime?.instant(in: zone) else { return false }
            return interval.contains(slot)
        }.map { items[$0] }
    }

    func nearest(to now: Date) -> [Occurrence] {
        let calendar = Calendar.gregorian(zone)
        var found = Dictionary(singles.values.joined().map { ($0.item, $0) }) { first, _ in first }.map(\.value)
        for series in series {
            if Task.isCancelled { return [] }
            guard let slot = Self.nearest(in: series, to: now) else { continue }
            let end = series.days.map { calendar.adding(days: $0, to: slot) } ?? slot + series.length
            found.append(Occurrence(start: slot, end: end, item: series.item))
        }
        return found
    }

    private static func nearest(in series: Series, to now: Date) -> Date? {
        func slots(_ from: Date, _ through: Date) -> [Date] { series.slots(from, through).filter { !series.skipped.contains($0) }.sorted() }
        let ongoing = now - series.length
        let last = min(series.end, now)
        for days in searchReach {
            let reach = TimeInterval(days) * 86_400
            if let next = slots(max(ongoing, series.first), max(now, series.first) + reach).first(where: { $0 > ongoing }) { return next }
        }
        for days in searchReach {
            if let latest = slots(last - TimeInterval(days) * 86_400, last).last { return latest }
        }
        return slots(series.first, last).last
    }

    public func event(_ occurrence: Occurrence, id: String, calendar: String) -> Event? {
        let current = chunked(Self.chunk(occurrence.start)).first { slot in
            guard slot.start == occurrence.start else { return false }
            let item = items[slot.item]
            return item.id == id && (item.calendar ?? "") == calendar
        }
        return current.map(event)
    }

    public func event(_ occurrence: Occurrence) -> Event {
        let master = items[occurrence.item]
        guard master.recurrence?.isEmpty == false else { return master }
        var event = master
        let zone = master.start.zone ?? self.zone
        event.id += "_" + Placement(start: occurrence.start, zone: zone, allDay: master.start.isDay).compact(occurrence.start)
        event.recurringEventId = master.id
        event.recurrence = nil
        if master.start.isDay {
            let calendar = Calendar.gregorian(zone)
            event.start = .day(calendar.dateComponents([.year, .month, .day], from: occurrence.start))
            event.end = .day(calendar.dateComponents([.year, .month, .day], from: occurrence.end))
        } else {
            if case .moment(_, let zone) = master.start { event.start = .moment(occurrence.start, zone: zone) }
            if case .moment(_, let zone) = master.end { event.end = .moment(occurrence.end, zone: zone) }
        }
        event.originalStartTime = event.start
        return event
    }

    @discardableResult public func warm(around interval: DateInterval) -> Task<Void, Never> {
        let visible = Self.chunks(interval.start, interval.end)
        let range = visible.lowerBound - 6...visible.upperBound + 6
        return memo.withLock { memo in
            if let warming = memo.warming, warming.range == range { return warming.task }
            memo.warming?.task.cancel()
            memo.chunks = memo.chunks.filter { range.contains($0.key) }
            let middle = (range.lowerBound + range.upperBound) / 2
            let wanted = range.sorted { abs($0 - middle) < abs($1 - middle) }
            let task = Task.detached(priority: .userInitiated) { [self] in
                for chunk in wanted where !Task.isCancelled {
                    _ = chunked(chunk)
                }
            }
            memo.warming = (range, task)
            return task
        }
    }

    private func chunked(_ chunk: Int) -> [Occurrence] {
        if let cached = memo.withLock({ $0.chunks[chunk] }) { return cached }
        let built = build(chunk)
        memo.withLock { $0.chunks[chunk] = built }
        return built
    }

    private func build(_ chunk: Int) -> [Occurrence] {
        let start = Self.start(of: chunk)
        let end = Self.start(of: chunk + 1)
        let calendar = Calendar.gregorian(zone)
        var result = singles[chunk] ?? []
        for series in series {
            let reach = series.length + 86_400
            guard series.first < end, series.end + reach > start else { continue }
            for slot in series.slots(start - reach, end) where !series.skipped.contains(slot) {
                let finish = series.days.map { calendar.adding(days: $0, to: slot) } ?? slot + series.length
                let occurrence = Occurrence(start: slot, end: finish, item: series.item)
                if Self.overlaps(occurrence, start, end) { result.append(occurrence) }
            }
        }
        result.sort { $0.start == $1.start ? key($0) < key($1) : $0.start < $1.start }
        return result
    }

    private func key(_ occurrence: Occurrence) -> (String, String) {
        let item = items[occurrence.item]
        return (item.id, item.calendar ?? "")
    }

    static func compile(_ rules: RepeatRules) -> Slots? {
        let lines = rules.lines.filter { !$0.hasPrefix("EXDATE") }
        guard lines.count == 1, lines[0].hasPrefix("RRULE:") else { return nil }
        var rule: [String: String] = [:]
        for part in lines[0].dropFirst(6).split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return nil }
            rule[pair[0]] = rule[pair[0]] ?? pair[1]
        }
        let allowed: Set = ["FREQ", "INTERVAL", "UNTIL", "WKST", "BYDAY", "BYMONTHDAY"]
        guard Set(rule.keys).isSubset(of: allowed), let interval = Int(rule["INTERVAL"] ?? "1"), interval > 0 else { return nil }

        let placement = rules.placement
        let anchor = Self.day(placement.wall(placement.start))
        let time = placement.wall(placement.start).timeIntervalSince1970 - TimeInterval(anchor) * 86_400
        let until = rules.end
        let (year, month, day) = civil(anchor)
        let byDay = rule["BYDAY"]?.split(separator: ",").map(String.init)
        let byMonthDay = rule["BYMONTHDAY"].map { $0.split(separator: ",").compactMap { Int($0) } }

        let matches: @Sendable (Int) -> Bool
        switch rule["FREQ"] {
        case "DAILY" where byDay == nil && byMonthDay == nil:
            matches = { ($0 - anchor) % interval == 0 }
        case "WEEKLY" where byMonthDay == nil:
            let codes = byDay ?? [weekdayCodes[weekday(anchor)]]
            let days = Set(codes.compactMap { weekdayCodes.firstIndex(of: $0) })
            guard !codes.isEmpty, days.count == codes.count else { return nil }
            let start = weekdayCodes.firstIndex(of: rule["WKST"] ?? "") ?? 1
            let first = anchor - (weekday(anchor) - start + 7) % 7
            matches = { days.contains(weekday($0)) && ($0 - (weekday($0) - start + 7) % 7 - first) / 7 % interval == 0 }
        case "MONTHLY":
            let monthDay: Int?
            let ordinal: (n: Int, weekday: Int)?
            switch (byDay, byMonthDay) {
            case (nil, nil):
                monthDay = day
                ordinal = nil
            case (nil, let days?) where days.count == 1 && days[0] != 0:
                monthDay = days[0]
                ordinal = nil
            case (let codes?, nil) where codes.count == 1:
                guard let n = Int(codes[0].dropLast(2)), n != 0, let code = weekdayCodes.firstIndex(of: String(codes[0].suffix(2))) else { return nil }
                monthDay = nil
                ordinal = (n, code)
            default: return nil
            }
            matches = {
                let date = civil($0)
                guard (date.year * 12 + date.month - year * 12 - month) % interval == 0 else { return false }
                let length = monthLength(date.year, date.month)
                if let monthDay { return monthDay > 0 ? date.day == monthDay : length + monthDay + 1 == date.day }
                guard let ordinal, weekday($0) == ordinal.weekday else { return false }
                return ordinal.n > 0 ? (date.day - 1) / 7 + 1 == ordinal.n : (length - date.day) / 7 + 1 == -ordinal.n
            }
        case "YEARLY" where byDay == nil && byMonthDay == nil:
            matches = {
                let date = civil($0)
                return date.month == month && date.day == day && (date.year - year) % interval == 0
            }
        default: return nil
        }

        return { from, through in
            var slots = from <= placement.start ? [placement.start] : []
            let last = min(through, until)
            let low = max(anchor + 1, Self.day(placement.wall(from)) - 1)
            let high = Self.day(placement.wall(last)) + 1
            guard low <= high else { return slots }
            let edge = (Date(timeIntervalSince1970: TimeInterval(low - 3) * 86_400), Date(timeIntervalSince1970: TimeInterval(high + 3) * 86_400))
            let offset = placement.zone.secondsFromGMT(for: edge.0)
            let steady = placement.zone.secondsFromGMT(for: edge.1) == offset
                && (placement.zone.nextDaylightSavingTimeTransition(after: edge.0).map { $0 > edge.1 } ?? true)
            for day in low...high where matches(day) {
                let wall = TimeInterval(day) * 86_400 + time
                let slot = steady ? Date(timeIntervalSince1970: wall - TimeInterval(offset)) : placement.instant(Date(timeIntervalSince1970: wall))
                if slot > last { break }
                if slot >= from, slot != slots.last { slots.append(slot) }
            }
            return slots
        }
    }

    private static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let index = (5 * dayOfYear + 2) / 153
        let month = index < 10 ? index + 3 : index - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * index + 2) / 5 + 1)
    }

    private static func day(_ wall: Date) -> Int { Int((wall.timeIntervalSince1970 / 86_400).rounded(.down)) }

    private static func weekday(_ day: Int) -> Int { ((day + 4) % 7 + 7) % 7 }

    private static func monthLength(_ year: Int, _ month: Int) -> Int {
        if month == 2 { return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28 }
        return [4, 6, 9, 11].contains(month) ? 30 : 31
    }

    private static func overlaps(_ occurrence: Occurrence, _ start: Date, _ end: Date) -> Bool {
        occurrence.start < end && (occurrence.end > start || occurrence.start >= start)
    }

    static func chunk(_ date: Date) -> Int { Int((date.timeIntervalSinceReferenceDate / chunkLength).rounded(.down)) }

    private static func chunks(_ start: Date, _ end: Date) -> ClosedRange<Int> { chunk(start)...chunk(max(start, end - 0.001)) }

    private static func start(of chunk: Int) -> Date { Date(timeIntervalSinceReferenceDate: TimeInterval(chunk) * chunkLength) }
}
