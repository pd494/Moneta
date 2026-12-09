import Foundation

public enum RecurrenceExpander {
    public static let maximumOccurrences = 730

    public static func occurrences(
        of series: RecurringSeries,
        overrides: [OriginalStart: OccurrenceOverride] = [:],
        in window: DateInterval
    ) -> [SeriesOccurrence] {
        let timeline = Timeline(series)
        let excluded = Set(series.recurrence.exclusions)
        var found: [OriginalStart: EventTime] = [:]

        if let rule = timeline.floatingRule {
            let day: TimeInterval = 86_400
            let lower = timeline.zoneClock.floating(window.start) - timeline.longestSpan - day
            let upper = timeline.zoneClock.floating(window.end) + day
            // Foundation restarts COUNT at the range start, so counted rules walk from the series start.
            let starts = rule.end.occurrences == nil
                ? AnySequence(rule.recurrences(of: timeline.firstFloating, in: lower..<upper))
                : AnySequence(rule.recurrences(of: timeline.firstFloating).lazy.prefix { $0 < upper })
            let generated = starts.lazy
                .map(timeline.original(atFloating:))
                .filter { !excluded.contains($0) && overrides[$0] == nil }
                .compactMap { original in timeline.time(starting: original).map { (original, $0) } }
                .filter { timeline.overlaps($0.1, window) }
                .prefix(maximumOccurrences)
            for (original, time) in generated { found[original] = time }
        }
        for original in series.recurrence.additions where !excluded.contains(original) && overrides[original] == nil {
            if let time = timeline.time(starting: original), timeline.overlaps(time, window) { found[original] = time }
        }
        for case (let original, .takesPlace(let time)) in overrides
        where !excluded.contains(original) && timeline.overlaps(time, window) && timeline.produces(original) {
            found[original] = time
        }

        return found
            .sorted { timeline.isOrdered($0.key, $0.value, before: $1.key, $1.value) }
            .prefix(maximumOccurrences)
            .map { SeriesOccurrence(key: OccurrenceKey(series: series.id, originalStart: $0.key), time: $0.value) }
    }

    public static func seriesEnd(of series: RecurringSeries) -> Date? {
        let timeline = Timeline(series)
        let excluded = Set(series.recurrence.exclusions)
        var ends: [Date] = []

        if let rule = timeline.floatingRule {
            guard rule.end.date != nil || rule.end.occurrences != nil else { return nil }
            let lastRuleEnd = rule.recurrences(of: timeline.firstFloating)
                .map(timeline.original(atFloating:))
                .filter { !excluded.contains($0) }
                .compactMap { timeline.time(starting: $0) }
                .last
            ends += lastRuleEnd.map { [timeline.span(of: $0).end] } ?? []
        }
        for original in series.recurrence.additions where !excluded.contains(original) {
            if let time = timeline.time(starting: original) { ends.append(timeline.span(of: time).end) }
        }
        return ends.max() ?? timeline.span(of: series.first).end
    }
}

private struct Timeline {
    let series: RecurringSeries
    let zoneClock: WallClock
    let ruleClock: WallClock
    let firstFloating: Date
    let longestSpan: TimeInterval

    init(_ series: RecurringSeries) {
        self.series = series
        zoneClock = WallClock(zone: series.zone)
        switch series.first {
        case .allDay(let range):
            ruleClock = .utc
            firstFloating = WallClock.floating(of: range.first)
            longestSpan = TimeInterval(range.dayCount) * 86_400
        case .timed(let range):
            ruleClock = zoneClock
            firstFloating = zoneClock.floating(range.start)
            longestSpan = range.end.timeIntervalSince(range.start)
        }
    }

    var floatingRule: Calendar.RecurrenceRule? {
        guard var rule = series.recurrence.rule else { return nil }
        rule.calendar.timeZone = .gmt
        rule.matchingPolicy = .strict
        if let until = rule.end.date { rule.end = .afterDate(ruleClock.floating(until)) }
        return rule
    }

    func original(atFloating floating: Date) -> OriginalStart {
        switch series.first {
        case .allDay: .day(WallClock.day(of: floating))
        case .timed: .instant(ruleClock.instant(floating: floating))
        }
    }

    func produces(_ original: OriginalStart) -> Bool {
        if series.recurrence.additions.contains(original) { return true }
        guard let rule = floatingRule else { return false }
        let day: TimeInterval = 86_400
        let near = switch original {
        case .day(let day): WallClock.floating(of: day)
        case .instant(let instant): ruleClock.floating(instant)
        }
        let starts = rule.end.occurrences == nil
            ? AnySequence(rule.recurrences(of: firstFloating, in: near - day..<near + day))
            : AnySequence(rule.recurrences(of: firstFloating).lazy.prefix { $0 < near + day })
        return starts.contains { self.original(atFloating: $0) == original }
    }

    func time(starting original: OriginalStart) -> EventTime? {
        switch (series.first, original) {
        case (.allDay(let range), .day(let day)):
            (try? DayRange(first: day, endExclusive: day.adding(days: range.dayCount))).map(EventTime.allDay)
        case (.timed(let range), .instant(let start)):
            (try? TimedRange(
                start: start,
                end: start + range.end.timeIntervalSince(range.start),
                startZone: range.startZone,
                endZone: range.endZone
            )).map(EventTime.timed)
        default:
            nil
        }
    }

    func span(of time: EventTime) -> (start: Date, end: Date) {
        switch time {
        case .allDay(let range):
            (zoneClock.instant(of: range.first, hour: 0, minute: 0, second: 0),
             zoneClock.instant(of: range.endExclusive, hour: 0, minute: 0, second: 0))
        case .timed(let range):
            (range.start, range.end)
        }
    }

    func overlaps(_ time: EventTime, _ window: DateInterval) -> Bool {
        let span = span(of: time)
        return span.start < window.end && span.end > window.start
    }

    func isOrdered(_ left: OriginalStart, _ leftTime: EventTime, before right: OriginalStart, _ rightTime: EventTime) -> Bool {
        let leftStart = span(of: leftTime).start
        let rightStart = span(of: rightTime).start
        return leftStart == rightStart ? sortValue(left) < sortValue(right) : leftStart < rightStart
    }

    private func sortValue(_ original: OriginalStart) -> TimeInterval {
        switch original {
        case .day(let day): WallClock.floating(of: day).timeIntervalSince1970
        case .instant(let instant): instant.timeIntervalSince1970
        }
    }
}
