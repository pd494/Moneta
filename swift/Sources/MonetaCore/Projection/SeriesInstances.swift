import Foundation

extension Event {
    var occurrenceID: OccurrenceID {
        guard case .exception(let series, let originalStart) = role else { return .event(id) }
        return .instance(OccurrenceKey(series: series, originalStart: originalStart))
    }

    func series(zone: TimeZone) -> RecurringSeries? {
        guard case .series(let recurrence) = role else { return nil }
        let seriesZone = if case .timed(let range) = time { range.startZone } else { zone }
        return RecurringSeries(id: id, first: time, recurrence: recurrence, zone: seriesZone)
    }

    func instance(at key: OccurrenceKey) -> Event? {
        guard key.series == id, let series = series(zone: .gmt) else { return nil }
        let moment = DateInterval(start: key.originalStart.instant(in: .gmt), duration: 1)
        return RecurrenceExpander.occurrences(of: series, in: moment)
            .first { $0.key == key }
            .map { instance(key, time: $0.time) }
    }

    func instance(_ key: OccurrenceKey, time: EventTime) -> Event {
        var instance = self
        instance.role = .exception(of: id, originalStart: key.originalStart)
        instance.time = time
        return instance
    }

    var seriesEnd: Date? {
        guard let series = series(zone: .gmt) else { return nil }
        return RecurrenceExpander.seriesEnd(of: series).map { $0.addingTimeInterval(14 * 3600) } ?? .distantFuture
    }
}

extension EventTime {
    var originalStart: OriginalStart {
        switch self {
        case .timed(let range): .instant(range.start)
        case .allDay(let days): .day(days.first)
        }
    }

    func shifted(from before: EventTime, to after: EventTime) -> EventTime? {
        switch (self, before, after) {
        case (.timed(let series), .timed(let old), .timed(let new)):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = series.startZone
            let delta = calendar.dateComponents([.day, .hour, .minute, .second], from: old.start, to: new.start)
            guard let start = calendar.date(byAdding: delta, to: series.start) else { return nil }
            let length = new.end.timeIntervalSince(new.start)
            return (try? TimedRange(start: start, end: start + length, startZone: new.startZone, endZone: new.endZone)).map(EventTime.timed)
        case (.allDay(let series), .allDay(let old), .allDay(let new)):
            let first = series.first.adding(days: old.first.days(until: new.first))
            return (try? DayRange(first: first, endExclusive: first.adding(days: new.dayCount))).map(EventTime.allDay)
        default:
            return nil
        }
    }
}

extension OriginalStart {
    func instant(in zone: TimeZone) -> Date {
        switch self {
        case .day(let day): day.start(in: zone)
        case .instant(let instant): instant
        }
    }
}

extension OccurrenceID {
    var stableID: String {
        switch self {
        case .event(let id): id.rawValue
        case .instance(let key): "\(key.series)_\(key.originalStart.basicFormat)"
        }
    }
}

private extension OriginalStart {
    var basicFormat: String {
        switch self {
        case .day(let day): day.description.filter(\.isNumber)
        case .instant(let instant): instant.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
        }
    }
}
