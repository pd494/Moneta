import Foundation

public struct LoadedCalendars: Codable, Sendable {
    public struct Change: Sendable {
        public let removed: [Event]
        public let added: [Event]

        public init(removed: [Event], added: [Event]) {
            self.removed = removed
            self.added = added
        }

        public var reversed: Change { Change(removed: added, added: removed) }
    }

    private static let defaultLength = 60

    public private(set) var calendars: [CalendarListEntry] = []
    private var items: [String: [Event]] = [:]

    public init() {}

    public var events: [Event] { items.values.flatMap(\.self) }

    public mutating func add(_ arrival: Events.Arrival) {
        switch arrival {
        case .calendars(let listed):
            calendars = listed
            let ids = Set(listed.map(\.id))
            items = items.filter { ids.contains($0.key) }
        case .events(let events, let calendar):
            items[calendar] = events
        }
    }

    public mutating func apply(_ change: Change) {
        for event in change.removed + change.added {
            items[event.calendar ?? ""]?.removeAll { $0.id == event.id }
        }
        for event in change.added {
            items[event.calendar ?? "", default: []].append(event)
        }
    }

    public func creating(_ edit: EventEdit, in calendar: String, zone: TimeZone) throws -> Change {
        guard let id = edit.id else { throw HTTPError(400, "a new event needs an id") }
        let times = try edit.times(current: nil, userZone: zone, defaultLength: Self.defaultLength)
        var event = try edited(Event(["id": .string(id), "start": times.start.wire, "end": times.end.wire]), edit, current: nil, zone: zone)
        event.calendar = calendar
        event.color = calendars.first { $0.id == calendar }?.backgroundColor
        return Change(removed: [], added: [event])
    }

    public func editing(_ event: Event, scope: Scope, _ edit: EventEdit, zone: TimeZone) throws -> Change {
        guard let seriesID = event.recurringEventId, scope != .this, let series = stored(seriesID, in: event.calendar) else {
            let old = stored(event.id, in: event.calendar)
            return Change(removed: old.map { [$0] } ?? [], added: [try edited(event, edit, current: event, zone: zone)])
        }
        let seriesZone = series.start.zone ?? zone
        let exceptions = exceptions(of: seriesID, in: event.calendar)
        let slot = event.originalStartTime?.instant(in: seriesZone) ?? .distantPast
        let later = exceptions.filter { ($0.originalStartTime ?? $0.start).instant(in: seriesZone) >= slot }
        let cancelled = later.filter { $0.status == "cancelled" }.compactMap { $0.originalStartTime?.instant(in: seriesZone) }
        guard scope == .following, let split = try split(series, at: event, cancelled: cancelled, moving: edit.start != nil, zone: seriesZone) else {
            var changes = RepeatingEvents.seriesEdit(edit, dragged: event, onto: series, in: seriesZone)
            let moves = changes.start != nil || changes.allDay != nil || changes.startZone != nil
            if moves {
                changes.excluding = exceptions.filter { $0.status == "cancelled" }.compactMap { $0.originalStartTime?.instant(in: seriesZone) }
            }
            let moved = changes.calendar.map { $0 != event.calendar } == true
            let orphaned = moved || moves ? exceptions : []
            return Change(removed: [series] + orphaned, added: [try edited(series, changes, current: series, zone: zone)])
        }
        guard let id = edit.id else { throw HTTPError(400, "a new series needs an id") }
        var following = split.following
        following.id = id
        let changes = RepeatingEvents.seriesEdit(edit, dragged: event, onto: following, in: seriesZone)
        return Change(removed: [series] + later, added: [split.earlier, try edited(following, changes, current: following, zone: zone)])
    }

    public func deleting(_ event: Event, scope: Scope, zone: TimeZone) throws -> Change {
        guard let seriesID = event.recurringEventId else { return Change(removed: [event], added: []) }
        let old = stored(event.id, in: event.calendar).map { [$0] } ?? []
        guard scope != .this, let series = stored(seriesID, in: event.calendar) else {
            var cancelled = event
            cancelled.status = "cancelled"
            return Change(removed: old, added: [cancelled])
        }
        let seriesZone = series.start.zone ?? zone
        let exceptions = exceptions(of: seriesID, in: event.calendar)
        guard scope == .following, let split = try split(series, at: event, cancelled: [], moving: false, zone: seriesZone) else {
            return Change(removed: [series] + exceptions, added: [])
        }
        let slot = event.originalStartTime?.instant(in: seriesZone) ?? .distantPast
        let later = exceptions.filter { ($0.originalStartTime ?? $0.start).instant(in: seriesZone) >= slot }
        return Change(removed: [series] + later, added: [split.earlier])
    }

    private func events(in calendar: String?) -> [Event] {
        items[calendar ?? "", default: []]
    }

    private func stored(_ id: String, in calendar: String?) -> Event? {
        events(in: calendar).first { $0.id == id }
    }

    private func exceptions(of seriesID: String, in calendar: String?) -> [Event] {
        events(in: calendar).filter { $0.recurringEventId == seriesID }
    }

    private func split(_ series: Event, at event: Event, cancelled: [Date], moving: Bool, zone: TimeZone) throws -> (earlier: Event, following: Event)? {
        guard let slot = event.originalStartTime?.instant(in: zone) else { return nil }
        let placement = Placement(start: series.start.instant(in: zone), zone: zone, allDay: series.start.isDay)
        let rules = try RepeatRules(lines: series.recurrence ?? [], placement: placement).split(at: slot, cancelled: cancelled, moving: moving)
        guard let earlierRules = rules.earlier else { return nil }
        var earlier = series
        earlier.recurrence = earlierRules
        return (earlier, series.starting(at: rules.start, in: zone, rules: rules.following))
    }

    private func edited(_ event: Event, _ edit: EventEdit, current: Event?, zone: TimeZone) throws -> Event {
        var event = event
        if let title = edit.title { event.summary = title }
        if let location = edit.location { event.location = location.isEmpty ? nil : location }
        if let description = edit.description { event.description = description.isEmpty ? nil : description }
        if current == nil || edit.movesTime || edit.repeats {
            let times = try edit.times(current: current, userZone: zone, defaultLength: Self.defaultLength)
            event.start = times.start
            event.end = times.end
            if let recurrence = times.recurrence { event.recurrence = recurrence.isEmpty ? nil : recurrence }
        }
        if let calendar = edit.calendar, calendar != event.calendar {
            event.calendar = calendar
            if event.colorId == nil { event.color = calendars.first { $0.id == calendar }?.backgroundColor }
        }
        return event
    }
}
