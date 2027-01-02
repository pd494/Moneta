import Foundation

public struct PhoneCalendars: Sendable {
    public struct Calendar: Sendable, Equatable {
        let id: String
        let name: String
        let color: String
        let source: String
        let mine: Bool

        public init(id: String, name: String, color: String, source: String, mine: Bool) {
            self.id = PhoneCalendars.prefix + id
            self.name = name
            self.color = color
            self.source = source
            self.mine = mine
        }
    }

    public struct Guest: Sendable, Equatable {
        let email: String
        let name: String?
        let answer: Event.Response
        let me: Bool

        public init(email: String, name: String?, answer: Event.Response, me: Bool) {
            self.email = email
            self.name = name
            self.answer = answer
            self.me = me
        }
    }

    public struct Slot: Sendable, Equatable {
        let series: String
        let date: Date
        let changed: Bool

        public init(series: String, date: Date, changed: Bool) {
            self.series = series
            self.date = date
            self.changed = changed
        }
    }

    public struct Item: Sendable, Equatable {
        let id: String
        let uid: String?
        let calendar: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let zone: TimeZone?
        let place: String?
        let notes: String?
        let free: Bool
        let alerts: [Int]
        let guests: [Guest]
        let organizer: Guest?
        let slot: Slot?

        public init(
            id: String, uid: String?, calendar: String, title: String, start: Date, end: Date, allDay: Bool, zone: TimeZone?, place: String?, notes: String?,
            free: Bool, alerts: [Int], guests: [Guest], organizer: Guest?, slot: Slot?
        ) {
            self.id = id
            self.uid = uid
            self.calendar = PhoneCalendars.prefix + calendar
            self.title = title
            self.start = start
            self.end = end
            self.allDay = allDay
            self.zone = zone
            self.place = place
            self.notes = notes
            self.free = free
            self.alerts = alerts
            self.guests = guests
            self.organizer = organizer
            self.slot = slot
        }
    }

    public struct Series: Sendable, Equatable {
        let first: Item
        let rules: [String]

        public init(first: Item, rules: [String]) {
            self.first = first
            self.rules = rules
        }
    }

    public static let account = "phone"
    private static let prefix = "phone:"

    private let calendars: [Calendar]
    private let items: [Item]
    private let series: [Series]
    private let events: [String: [Event]]

    public init(_ calendars: [Calendar] = [], items: [Item] = [], series: [Series] = [], in window: DateInterval = DateInterval(), zone: TimeZone = .current) {
        let colors = Dictionary(calendars.map { ($0.id, $0.color) }) { $1 }
        let known = Dictionary(series.map { ($0.first.id, $0) }) { first, _ in first }
        var events = Dictionary(grouping: items) { $0.slot?.series }.flatMap { id, items in
            id.flatMap { known[$0] }.flatMap { try? $0.events(items, in: window, zone: zone) } ?? items.compactMap { try? $0.event(zone: zone) }
        }
        for index in events.indices { events[index].color = events[index].calendar.flatMap { colors[$0] } }
        self.init(calendars, items, series, events: Dictionary(grouping: events) { $0.calendar ?? "" })
    }

    private init(_ calendars: [Calendar], _ items: [Item], _ series: [Series], events: [String: [Event]]) {
        self.calendars = calendars
        self.items = items
        self.series = series
        self.events = events
    }

    public static func has(_ calendar: String?) -> Bool { calendar?.hasPrefix(prefix) == true }

    static func identifier(of calendar: String) -> String { String(calendar.dropFirst(prefix.count)) }

    public func without(_ emails: Set<String>) -> PhoneCalendars {
        let connected = Set(calendars.filter { emails.contains($0.source.lowercased()) || emails.contains($0.name.lowercased()) }.map(\.source))
        return PhoneCalendars(calendars.filter { !connected.contains($0.source) }, items, series, events: events)
    }

    public var mine: Set<String> { Set(calendars.filter(\.mine).map(\.id)) }

    public func add(to loaded: inout LoadedCalendars) {
        guard !calendars.isEmpty else { return }
        arrivals.forEach { loaded.add($0) }
    }

    public var arrivals: [Events.Arrival] {
        let entries = calendars.map { CalendarListEntry(id: $0.id, name: $0.name, color: $0.color, role: $0.mine ? .writer : .reader) }
        return [.calendars(entries, account: Self.account)] + calendars.map { .events(events[$0.id] ?? [], calendar: $0.id, account: Self.account) }
    }
}

extension PhoneCalendars: Equatable {
    public static func == (one: PhoneCalendars, other: PhoneCalendars) -> Bool {
        one.calendars == other.calendars && one.items == other.items && one.series == other.series
    }
}

extension PhoneCalendars.Series {
    fileprivate func events(_ items: [PhoneCalendars.Item], in window: DateInterval, zone: TimeZone) throws -> [Event] {
        var master = try first.event(zone: zone)
        master.recurrence = rules
        let expected = Set(Occurrences([master], zone: zone).occurrences(in: window).map(\.start).filter { $0 >= window.start })
        let usual = items.filter { $0.slot?.changed == false }, changed = items.filter { $0.slot?.changed == true }
        let found = Set(usual.compactMap(\.slot?.date).filter { $0 >= window.start })
        guard found.isSubset(of: expected) else { return try items.map { try $0.event(zone: zone) } }
        let placement = Placement(start: first.start, zone: master.start.zone ?? zone, allDay: first.allDay)
        master.recurrence = RepeatRules(lines: rules, placement: placement).skipping(expected.subtracting(found).subtracting(changed.compactMap(\.slot?.date)))
        return try [master] + changed.map { item in
            var event = try item.event(zone: zone)
            event.recurringEventId = master.id
            event.originalStartTime = item.slot.map { first.time($0.date, zone: zone) }
            return event
        }
    }
}

extension PhoneCalendars.Item {
    fileprivate func time(_ date: Date, zone: TimeZone) -> Event.Time {
        allDay ? .day(Calendar.gregorian(zone).dateComponents([.year, .month, .day], from: date)) : .moment(date, zone: self.zone?.identifier)
    }

    fileprivate func event(zone: TimeZone) throws -> Event {
        let days = Calendar.gregorian(zone)
        let last = allDay ? max(days.adding(days: 1, to: days.startOfDay(for: end - 1)), days.adding(days: 1, to: days.startOfDay(for: start))) : end
        var raw: [String: JSON] = [
            "id": .string(slot.map { PhoneEventID.text($0.series, slot: $0.date, allDay: allDay, zone: zone) } ?? id), "summary": .string(title),
            "start": time(start, zone: zone).wire, "end": time(last, zone: zone).wire,
            "reminders": ["useDefault": .bool(false), "overrides": .array(alerts.map { ["method": .string("popup"), "minutes": .number(Double($0))] })],
            "transparency": .string((free ? Event.Availability.free : .busy).rawValue),
        ]
        if let uid { raw["iCalUID"] = .string(uid) }
        if let place, !place.isEmpty { raw["location"] = .string(place) }
        if let notes, !notes.isEmpty { raw["description"] = .string(notes) }
        if let organizer { raw["organizer"] = try JSON(organizer.attendee) }
        if !guests.isEmpty { raw["attendees"] = try JSON(guests.map(\.attendee)) }
        var event = try Event(raw.mapValues(\.withoutNulls))
        (event.calendar, event.account) = (calendar, PhoneCalendars.account)
        return event
    }
}

private extension PhoneCalendars.Guest {
    var attendee: Event.Attendee { Event.Attendee(email: email, displayName: name, responseStatus: answer, me: me ? true : nil) }
}

private extension JSON {
    var withoutNulls: JSON {
        guard case .object(let fields) = self else { return self }
        return .object(fields.filter { $0.value != .null })
    }
}
