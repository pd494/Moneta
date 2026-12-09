import Foundation

extension StoreReader {
    func projection(of ids: [EventID]) throws -> Projection {
        try Projection(remote: remoteRecords(of: ids.map(\.rawValue)), outbox: outbox())
    }

    func occurrence(_ id: EventID) throws -> Occurrence? {
        guard let projected = try projection(of: [id]).events[id],
              let calendar = try calendar(projected.event.calendar) else { return nil }
        return Occurrence(id: .event(id), event: projected.event, time: projected.event.time, calendar: calendar, sync: projected.sync)
    }

    func occurrence(_ key: OccurrenceKey) throws -> Occurrence? {
        guard let projected = try projection(of: [key.series]).instance(key),
              let calendar = try calendar(projected.event.calendar) else { return nil }
        return Occurrence(id: .instance(key), event: projected.event, time: projected.event.time, calendar: calendar, sync: projected.sync)
    }

    func agenda(in range: DateInterval, zone: TimeZone, now: Date) throws -> Agenda {
        let outbox = try outbox()
        let projection = Projection(remote: try remoteRecords(overlapping: range, or: outbox.compactMap { $0.op.address?.event }), outbox: outbox)
        let calendars = try Dictionary(calendars().map { ($0.id, $0) }) { $1 }
        let occurrences = projection.events.values.flatMap { item -> [Occurrence] in
            guard let calendar = calendars[item.event.calendar] else { return [] }
            guard let series = item.event.series(zone: zone) else {
                let span = item.event.time.interval(in: zone)
                guard span.start < range.end, span.end > range.start else { return [] }
                return [Occurrence(id: .event(item.event.id), event: item.event, time: item.event.time, calendar: calendar, sync: item.sync)]
            }
            return RecurrenceExpander.occurrences(of: series, overrides: projection.overrides(of: series.id), in: range).compactMap { found in
                projection.instance(found.key, time: found.time).map {
                    Occurrence(id: .instance(found.key), event: $0.event, time: found.time, calendar: calendar, sync: $0.sync)
                }
            }
        }
        let sorted = occurrences.sorted {
            ($0.time.interval(in: zone).start, $0.event.title, $0.event.id.rawValue)
                < ($1.time.interval(in: zone).start, $1.event.title, $1.event.id.rawValue)
        }
        let dueTodos = try todoItems(TodoFilter(), now: now, zone: zone).filter { item in
            item.todo.due.map { range.start <= $0.instant(in: zone) && $0.instant(in: zone) < range.end } ?? false
        }
        return Agenda(range: range, occurrences: sorted, dueTodos: dueTodos)
    }
}

extension EventTime {
    func interval(in zone: TimeZone) -> DateInterval {
        switch self {
        case .timed(let range): DateInterval(start: range.start, end: range.end)
        case .allDay(let days): DateInterval(start: days.first.start(in: zone), end: days.endExclusive.start(in: zone))
        }
    }

    var anyZoneInterval: DateInterval {
        let utc = interval(in: .gmt)
        return DateInterval(start: utc.start.addingTimeInterval(-14 * 3600), end: utc.end.addingTimeInterval(12 * 3600))
    }
}

extension CivilDate {
    func start(in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
