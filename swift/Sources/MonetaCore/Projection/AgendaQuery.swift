import Foundation

extension StoreReader {
    func projectedEvents(_ ids: [EventID]) throws -> [EventID: ProjectedEvent] {
        let folded = try Projection.fold(remote: remoteEvents(ids), outbox: outbox())
        return folded.filter { ids.contains($0.key) }
    }

    func occurrence(_ id: EventID) throws -> Occurrence? {
        guard let projected = try projectedEvents([id])[id] else { return nil }
        return try occurrences([projected]).first
    }

    func agenda(in range: DateInterval, zone: TimeZone) throws -> Agenda {
        let outbox = try outbox()
        let remote = try remoteEvents(overlapping: range, or: outbox.compactMap { $0.op.address?.event })
        let visible = Projection.fold(remote: remote, outbox: outbox).values.filter {
            let span = $0.event.time.interval(in: zone)
            return span.start < range.end && span.end > range.start
        }
        let sorted = try occurrences(Array(visible)).sorted {
            ($0.time.interval(in: zone).start, $0.event.title, $0.event.id.rawValue)
                < ($1.time.interval(in: zone).start, $1.event.title, $1.event.id.rawValue)
        }
        return Agenda(range: range, occurrences: sorted)
    }

    private func occurrences(_ projected: [ProjectedEvent]) throws -> [Occurrence] {
        let calendars = try Dictionary(calendars().map { ($0.id, $0) }) { $1 }
        return projected.compactMap { item in
            calendars[item.event.calendar].map {
                Occurrence(id: .event(item.event.id), event: item.event, time: item.event.time, calendar: $0, sync: item.sync)
            }
        }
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
