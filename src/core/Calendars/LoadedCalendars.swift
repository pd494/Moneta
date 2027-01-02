import Foundation

public struct LoadedCalendars: Sendable {
    struct Source: Hashable {
        let account: String?
        let calendar: String?
    }

    private struct Holiday: Hashable {
        let name: String
        let start: Date
        let end: Date

        init?(_ event: Event) {
            guard event.start.isDay, event.recurrence?.isEmpty != false, event.attendees?.isEmpty != false, let name = event.summary?.lowercased() else { return nil }
            (self.name, start, end) = (name, event.start.instant(in: .gmt), event.end.instant(in: .gmt))
        }
    }

    public struct Change: Codable, Sendable {
        public let removed: [Event]
        public let added: [Event]

        private var seriesIDs: Set<String> { Set((removed + added).map { $0.recurringEventId ?? $0.id }) }

        var sources: Set<Source> { Set((removed + added).map(\.source)) }

        public func overlaps(_ other: Change) -> Bool {
            !seriesIDs.isDisjoint(with: other.seriesIDs)
        }

        func isReplaced(by later: Change) -> Bool {
            let events = later.removed + later.added
            return sources.isSubset(of: later.sources) && (removed + added).contains { event in events.contains { $0.id == event.id && $0.source == event.source } }
        }
    }

    private static let defaultLength = 60

    public private(set) var calendars: [CalendarListEntry] = []
    private var accounts: [String?] = []
    private var listed: [CalendarListEntry] = [] { didSet { pickCalendars() } }
    private var unavailable: Set<String?> = [] { didSet { if unavailable != oldValue { pickCalendars() } } }
    private var items: [Source: [Event]] = [:]

    public init() {}

    public var events: [Event] { events(in: calendars) }

    public func events(shownIn shown: Set<String>, with preferences: ShownEvents, finished: Set<String> = [], blocks: BlockChanges = BlockChanges()) -> [Event] {
        let events = blocks.applied(to: events(shownIn: shown))
        return preferences == ShownEvents() && finished.isEmpty ? events : events.filter { preferences.includes($0) && $0.todo.map(finished.contains) != true }
    }

    public func events(shownIn shown: Set<String>) -> [Event] {
        let sources = calendars.filter { shown.contains($0.id) }
        let events = holidaysOnce(events(in: sources))
        guard Set(sources.map(\.account)).count > 1 else { return events }
        return SharedEvents(events, accounts: accounts, writable: Set(calendars.filter(\.writable).map(\.id)), unavailable: unavailable).shownOnce
    }

    private func holidaysOnce(_ events: [Event]) -> [Event] {
        func isGoogle(_ event: Event) -> Bool { event.calendar.map(HolidayCalendar.isGoogle) == true }
        let holidays = Set(events.filter(isGoogle).compactMap(Holiday.init))
        guard !holidays.isEmpty else { return events }
        let readOnly = Set(calendars.filter { !$0.writable }.map(\.id))
        var seen: Set<Holiday> = []
        return events.filter { event in
            guard readOnly.contains(event.calendar ?? ""), let holiday = Holiday(event), holidays.contains(holiday) else { return true }
            return isGoogle(event) && seen.insert(holiday).inserted
        }
    }

    private func events(in calendars: [CalendarListEntry]) -> [Event] {
        calendars.flatMap { items[Source(account: $0.account, calendar: $0.id)] ?? [] }
    }

    @discardableResult public mutating func add(_ arrival: Events.Arrival) -> Bool {
        switch arrival {
        case .accounts(let ids):
            guard ids != accounts else { return false }
            accounts = ids
            unavailable.formIntersection(ids)
            listed = ids.flatMap { id in listed.filter { $0.account == id } }
            items = items.filter { ids.contains($0.key.account ?? "") }
        case .unavailable(let account):
            return unavailable.insert(account).inserted
        case .calendars(let entries, let account):
            let recovered = unavailable.remove(account) != nil
            let entries = entries.map { $0.owned(by: account) }
            guard entries != listed.filter({ $0.account == account }) else { return recovered }
            if !accounts.contains(account) { accounts.append(account) }
            listed = accounts.flatMap { id in id == account ? entries : listed.filter { $0.account == id } }
            let colors = Dictionary(entries.map { ($0.id, $0.backgroundColor) }) { $1 }
            items = items.filter { $0.key.account != account || colors[$0.key.calendar ?? ""] != nil }
            for source in items.keys where source.account == account {
                items[source] = items[source]?.map { $0.colored(byCalendar: colors[source.calendar ?? ""] ?? nil) }
            }
        case .events(let events, let calendar, let account):
            items[Source(account: account, calendar: calendar)] = events
        case .changes(let events, let deleted, let calendar, let account):
            guard !events.isEmpty || !deleted.isEmpty else { return false }
            let source = Source(account: account, calendar: calendar)
            let replaced = deleted.union(events.map(\.id))
            items[source, default: []].removeAll { replaced.contains($0.id) || deleted.contains($0.recurringEventId ?? "") }
            items[source, default: []] += events
        }
        return true
    }

    private mutating func pickCalendars() {
        func rank(_ entry: CalendarListEntry) -> (Int, Role) { (unavailable.contains(entry.account) ? 0 : 1, entry.accessRole ?? .none) }
        let best = Dictionary(listed.map { ($0.id, $0) }) { rank($1) > rank($0) ? $1 : $0 }
        calendars = listed.filter { best[$0.id]?.account == $0.account }
    }

    public mutating func replace(_ calendar: CalendarListEntry) {
        guard let index = listed.firstIndex(where: { $0.id == calendar.id && $0.account == calendar.account }) else { return }
        listed[index] = calendar
        let source = Source(account: calendar.account, calendar: calendar.id)
        items[source] = items[source]?.map { $0.colored(byCalendar: calendar.backgroundColor) }
    }

    public mutating func drop(_ calendar: String, of account: String?) {
        listed.removeAll { $0.id == calendar && $0.account == account }
        items[Source(account: account, calendar: calendar)] = nil
    }

    public mutating func apply(_ change: Change) {
        for event in change.removed + change.added {
            items[event.source]?.removeAll { $0.id == event.id }
        }
        for event in change.added {
            items[event.source, default: []].append(event)
        }
    }

    public func creating(_ edit: EventEdit, in calendar: String, zone: TimeZone) throws -> Change {
        guard let id = edit.id else { throw HTTPError(400, "a new event needs an id") }
        let times = try edit.times(current: nil, userZone: zone, defaultLength: Self.defaultLength)
        var event = try edited(Event(["id": .string(id), "start": times.start.wire, "end": times.end.wire]), edit, current: nil, zone: zone)
        let entry = calendars.first { $0.id == calendar }
        event.calendar = calendar
        event.account = entry?.account
        return Change(removed: [], added: [event.colored(byCalendar: entry?.backgroundColor)])
    }

    public func scopes(for event: Event, edit: EventEdit?, zone: TimeZone) -> [Scope] {
        guard let id = event.recurringEventId, let series = stored(id, near: event) else { return [.this] }
        let local = series.start.zone ?? zone
        let slot = (event.originalStartTime ?? event.start).instant(in: local)
        let first = slot == series.start.instant(in: local)
        let changesDay = edit?.changesDay(of: event, in: zone) ?? false
        var choices: [Scope] = []
        if edit?.calendar == nil, edit?.repeats != true, edit?.visibility == nil { choices.append(.this) }
        if !first { choices.append(.following) }
        if first || !changesDay { choices.append(.all) }
        return choices
    }

    public func editing(_ event: Event, scope: Scope, _ edit: EventEdit, zone: TimeZone) throws -> Change {
        guard let seriesID = event.recurringEventId, scope != .this, let series = stored(seriesID, near: event) else {
            let old = stored(event.id, near: event)
            return Change(removed: old.map { [$0] } ?? [], added: [try edited(event, edit, current: event, zone: zone)])
        }
        var edit = edit
        edit.displayZone = edit.displayZone ?? zone
        let seriesZone = series.start.zone ?? zone
        let exceptions = exceptions(of: seriesID, near: event)
        let later = exceptions.filter(following(event, in: seriesZone))
        let split = scope == .following ? try split(series, at: event, later: later, edit: edit, zone: seriesZone) : nil
        guard let split, let earlier = split.earlier else {
            return try rewriting(series, split?.edit ?? edit, dragged: event, exceptions: exceptions, zone: zone)
        }
        return try forking(series, into: earlier, split, dragged: event, replacing: later, id: edit.id, zone: zone)
    }

    private func rewriting(_ series: Event, _ edit: EventEdit, dragged event: Event, exceptions: [Event], zone: TimeZone) throws -> Change {
        let seriesZone = series.start.zone ?? zone
        var changes = RepeatingEvents.seriesEdit(edit, dragged: event, onto: series, in: seriesZone)
        let changesCalendar = changes.calendar.map { $0 != event.calendar } == true
        let moves = changes.start != nil || changes.allDay != nil || changes.startZone != nil
        if moves {
            changes.excluding = exceptions.filter { $0.status == "cancelled" }.compactMap { $0.originalStartTime?.instant(in: seriesZone) }
        }
        let rewritten = try edited(series, changes, current: series, zone: zone)
        guard !changesCalendar else { return Change(removed: [series] + exceptions, added: [rewritten]) }
        let live = exceptions.filter { $0.status != "cancelled" }
        if moves, series.account == PhoneCalendars.account, series.start.isDay == rewritten.start.isDay {
            return Change(removed: [series] + live, added: [rewritten] + live.map { $0.following(series, to: rewritten, in: seriesZone) })
        }
        let changed = live.compactMap { item -> (item: Event, slot: Date)? in
            guard let time = item.originalStartTime, !moves || time.isDay == rewritten.start.isDay else { return nil }
            return (item, time.instant(in: seriesZone))
        }
        let slots = rewritten.slots(through: changed.map(\.slot).max(), in: rewritten.start.zone ?? zone)
        let kept = try changed.filter { slots.contains($0.slot) }.map {
            try carried($0.item, from: series, to: rewritten, backTo: moves ? $0.slot : nil, zone: seriesZone)
        }
        return Change(removed: [series] + (moves ? exceptions : live), added: [rewritten] + kept)
    }

    private func carried(_ exception: Event, from old: Event, to new: Event, backTo slot: Date?, zone: TimeZone) throws -> Event {
        let before = try fields(of: old), after = try fields(of: new)
        var own = try fields(of: exception)
        for key in RepeatingEvents.overridable where own[key] == before[key] { own[key] = after[key] }
        var event = try Event(own)
        if event.colorId == new.colorId { event.color = new.color }
        if let slot {
            let aligned = new.starting(at: slot, in: new.start.zone ?? zone, rules: [])
            (event.start, event.end) = (aligned.start, aligned.end)
        } else if exception.start.isDay == old.start.isDay, old.duration(in: zone) != new.duration(in: zone) {
            event.end = new.starting(at: exception.start.instant(in: zone), in: exception.start.zone ?? zone, rules: []).end
        }
        return event
    }

    private func forking(
        _ series: Event, into earlier: Event, _ split: SeriesSplit, dragged event: Event, replacing later: [Event], id: String?, zone: TimeZone
    ) throws -> Change {
        guard let id else { throw HTTPError(400, "a new series needs an id") }
        var following = split.draft
        following.id = id
        let changes = RepeatingEvents.seriesEdit(split.edit, dragged: event, onto: following, in: series.start.zone ?? zone)
        let tail = try edited(following, changes, current: following, zone: zone)
        let copies = try projectedExceptions(split, on: tail, zone: tail.start.zone ?? zone)
        return Change(removed: [series] + later, added: [earlier, tail] + copies)
    }

    private func following(_ event: Event, in zone: TimeZone) -> (Event) -> Bool {
        let slot = event.originalStartTime?.instant(in: zone) ?? .distantPast
        return { ($0.originalStartTime ?? $0.start).instant(in: zone) >= slot }
    }

    public func deleting(_ event: Event, scope: Scope, zone: TimeZone) throws -> Change {
        guard let seriesID = event.recurringEventId else { return Change(removed: [event] + copies(of: event), added: []) }
        let old = stored(event.id, near: event).map { [$0] } ?? []
        guard scope != .this, let series = stored(seriesID, near: event) else {
            var cancelled = event
            cancelled.status = "cancelled"
            return Change(removed: old, added: [cancelled])
        }
        let seriesZone = series.start.zone ?? zone
        let exceptions = exceptions(of: seriesID, near: event)
        guard scope == .following, let earlier = try split(series, at: event, later: [], edit: nil, zone: seriesZone)?.earlier else {
            return Change(removed: [series] + exceptions + copies(of: series), added: [])
        }
        return Change(removed: [series] + exceptions.filter(following(event, in: seriesZone)), added: [earlier])
    }

    public func answering(_ event: Event, scope: Scope, _ response: Event.Response, comment: String? = nil) throws -> Change {
        if scope == .following { throw HTTPError(400, "an answer applies to one event or to the whole series", reason: "invalid") }
        guard scope == .all, let seriesID = event.recurringEventId, let series = stored(seriesID, near: event) else {
            let old = stored(event.id, near: event)
            return Change(removed: old.map { [$0] } ?? [], added: [latest(event).answered(response, comment: comment)])
        }
        let invites = ([series] + exceptions(of: seriesID, near: event)).filter { $0.myAnswer != nil }
        return Change(removed: invites, added: invites.map { $0.answered(response, comment: comment) })
    }

    public func guestNews(of event: Event, scope: Scope, edit: EventEdit?, zone: TimeZone, now: Date = .now) -> GuestNews? {
        let event = latest(event)
        let added = ((edit?.guests ?? []) + (edit?.optionalGuests ?? [])).filter { address in event.attendees?.contains { $0.has(address) } != true }
        let guests = event.otherGuests.count { $0.organizer != true } + added.count
        let details = edit?.guestDetails ?? []
        guard event.organizedByMe, guests > 0 else { return nil }
        if event.account == PhoneCalendars.account {
            let tells = edit.map { !details.isEmpty || $0.calendar != nil || $0.availability != nil } ?? true
            return tells ? GuestNews(guests: guests, details: details) : nil
        }
        guard edit == nil || !details.isEmpty else { return nil }
        let end = max(lastEnd(of: event, scope: scope, zone: zone), edit?.end ?? edit?.start ?? .distantPast)
        guard end > now || edit?.repeats == true || !added.isEmpty else { return nil }
        return GuestNews(guests: guests, details: details)
    }

    private func lastEnd(of event: Event, scope: Scope, zone: TimeZone) -> Date {
        let end = event.end.instant(in: zone)
        guard scope != .this, let id = event.recurringEventId, let series = stored(id, near: event) else { return end }
        let start = series.start.instant(in: zone)
        let placement = Placement(start: start, zone: series.start.zone ?? zone, allDay: series.start.isDay)
        let rules = RepeatRules(lines: series.recurrence ?? [], placement: placement).countedAsUntil()
        return max(end, rules.end + series.end.instant(in: zone).timeIntervalSince(start))
    }

    public func latest(_ event: Event) -> Event {
        if let stored = stored(event.id, near: event) { return stored }
        var event = event
        if let seriesID = event.recurringEventId, let series = stored(seriesID, near: event) { event.attendees = series.attendees }
        return event
    }

    public func event(_ alert: EventAlert, zone: TimeZone) -> Event? { event(alert.spot, zone: zone) }

    public func event(_ spot: EventSpot, zone: TimeZone) -> Event? {
        guard let item = items[spot.source]?.first(where: { $0.id == spot.event }), item.status != "cancelled" else { return nil }
        guard item.recurrence?.isEmpty == false else { return item }
        let exceptions = exceptions(of: item.id, near: item)
        if let changed = exceptions.first(where: { $0.originalStartTime?.instant(in: zone) == spot.start }) {
            return changed.status == "cancelled" ? nil : changed
        }
        let occurrences = Occurrences([item] + exceptions, zone: zone)
        return occurrences.occurrences(in: DateInterval(start: spot.start, duration: 1)).first { $0.start == spot.start }.map(occurrences.event)
    }

    public func awaits(_ spot: EventSpot) -> Bool {
        guard items[spot.source] == nil, accounts.contains(spot.account) else { return false }
        let known = listed.filter { $0.account == spot.account }
        return known.isEmpty || known.contains { $0.id == spot.calendar }
    }

    private func stored(_ id: String, near event: Event) -> Event? {
        items[event.source]?.first { $0.id == id }
    }

    private func copies(of event: Event) -> [Event] {
        guard let uid = event.iCalUID, event.organizedByMe else { return [] }
        return items.filter { $0.key.account != event.account && $0.key.account != PhoneCalendars.account }.values.joined().filter { $0.iCalUID == uid }
    }

    private func exceptions(of seriesID: String, near event: Event) -> [Event] {
        items[event.source, default: []].filter { $0.recurringEventId == seriesID }
    }

    private func split(_ series: Event, at event: Event, later: [Event], edit: EventEdit?, zone: TimeZone) throws -> SeriesSplit? {
        guard let slot = event.originalStartTime?.instant(in: zone) else { return nil }
        return try SeriesSplit(
            series: series, at: slot, instanceID: event.id, in: zone, edit: edit,
            raw: later.isEmpty ? [:] : fields(of: series), stored: later.map { ($0, try fields(of: $0)) })
    }

    private func fields(of event: Event) throws -> [String: JSON] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try JSONDecoder().decode([String: JSON].self, from: encoder.encode(event))
    }

    private func projectedExceptions(_ split: SeriesSplit, on tail: Event, zone: TimeZone) throws -> [Event] {
        guard !split.exceptions.isEmpty else { return [] }
        let changed = try split.edit.details(current: split.draft)
        let retained = try split.retained(on: tail, changed: Set(changed.keys), zone: zone)
        let occurrences = Occurrences([tail], zone: zone)
        return try retained.compactMap { slot, overrides in
            guard !overrides.isEmpty else { return nil }
            let matches = occurrences.occurrences(in: DateInterval(start: slot, duration: 1))
            guard let target = matches.first(where: { $0.start == slot }) else { throw HTTPError(409, "missing exception target") }
            let base = try fields(of: occurrences.event(target))
            return try Event(base.merging(overrides) { _, new in new })
        }
    }

    private func edited(_ event: Event, _ edit: EventEdit, current: Event?, zone: TimeZone) throws -> Event {
        var event = event
        var details = try edit.details(current: current)
        if let changed = edit.properties {
            var properties = event.extendedProperties ?? [:]
            properties["shared"] = (properties["shared"] ?? [:]).merging(changed) { _, new in new }.filter { !$0.value.isEmpty }
            details["extendedProperties"] = .object(properties.mapValues { .object($0.mapValues { .string($0) }) })
        }
        if !details.isEmpty {
            event = try Event(fields(of: event).merging(details) { _, new in new })
        }
        if current == nil || edit.movesTime || edit.repeats {
            let times = try edit.times(current: current, userZone: zone, defaultLength: Self.defaultLength)
            event.start = times.start
            event.end = times.end
            if let recurrence = times.recurrence { event.recurrence = recurrence.isEmpty ? nil : recurrence }
        }
        if let calendar = edit.calendar { event.calendar = calendar }
        if edit.colorId != nil || edit.calendar != nil {
            event.color = event.colorId == nil ? calendars.first { $0.id == event.calendar && $0.account == event.account }?.backgroundColor : nil
        }
        return event
    }
}

private extension Event {
    func following(_ old: Event, to new: Event, in zone: TimeZone) -> Event {
        guard let slot = originalStartTime?.instant(in: zone) else { return self }
        let moved = RepeatRules.shifted(slot, from: old.start.instant(in: zone), in: zone, to: new.start.instant(in: zone), in: new.start.zone ?? zone)
        var event = self
        event.originalStartTime = new.start.isDay ? .day(Calendar.gregorian(zone).dateComponents([.year, .month, .day], from: moved)) : .moment(moved, zone: new.start.zone?.identifier)
        return event
    }
}

extension Event {
    var source: LoadedCalendars.Source { LoadedCalendars.Source(account: account, calendar: calendar) }
}
