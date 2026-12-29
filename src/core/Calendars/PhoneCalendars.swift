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
        let guests: [Guest]

        public init(
            id: String, uid: String?, calendar: String, title: String, start: Date, end: Date, allDay: Bool, zone: TimeZone?, place: String?, notes: String?,
            free: Bool, guests: [Guest]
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
            self.guests = guests
        }
    }

    public static let account = "phone"
    private static let prefix = "phone:"

    private let calendars: [Calendar]
    private let items: [Item]
    private let events: [String: [Event]]

    public init(_ calendars: [Calendar] = [], items: [Item] = [], zone: TimeZone = .current) {
        let colors = Dictionary(calendars.map { ($0.id, $0.color) }) { $1 }
        self.init(calendars, items, events: Dictionary(grouping: items, by: \.calendar).mapValues { items in items.compactMap { try? $0.event(color: colors[$0.calendar], zone: zone) } })
    }

    private init(_ calendars: [Calendar], _ items: [Item], events: [String: [Event]]) {
        self.calendars = calendars
        self.items = items
        self.events = events
    }

    public func without(_ emails: Set<String>) -> PhoneCalendars {
        let connected = Set(calendars.filter { emails.contains($0.source.lowercased()) || emails.contains($0.name.lowercased()) }.map(\.source))
        return PhoneCalendars(calendars.filter { !connected.contains($0.source) }, items, events: events)
    }

    public var mine: Set<String> { Set(calendars.filter(\.mine).map(\.id)) }

    public func add(to loaded: inout LoadedCalendars) {
        guard !calendars.isEmpty else { return }
        loaded.add(.calendars(calendars.map { CalendarListEntry(id: $0.id, name: $0.name, color: $0.color, role: .reader) }, account: Self.account))
        for calendar in calendars { loaded.add(.events(events[calendar.id] ?? [], calendar: calendar.id, account: Self.account)) }
    }
}

extension PhoneCalendars: Equatable {
    public static func == (one: PhoneCalendars, other: PhoneCalendars) -> Bool { one.calendars == other.calendars && one.items == other.items }
}

extension PhoneCalendars.Item {
    fileprivate func event(color: String?, zone: TimeZone) throws -> Event {
        let days = Calendar.gregorian(zone)
        func time(_ date: Date) -> Event.Time {
            allDay ? .day(days.dateComponents([.year, .month, .day], from: date)) : .moment(date, zone: self.zone?.identifier)
        }
        let last = allDay ? max(days.adding(days: 1, to: days.startOfDay(for: end - 1)), days.adding(days: 1, to: days.startOfDay(for: start))) : end
        var raw: [String: JSON] = [
            "id": .string("\(id) \(Int(start.timeIntervalSince1970))"), "summary": .string(title), "start": time(start).wire, "end": time(last).wire,
            "reminders": ["useDefault": .bool(false)], "transparency": .string((free ? Event.Availability.free : .busy).rawValue),
        ]
        if let uid { raw["iCalUID"] = .string(uid) }
        if let place, !place.isEmpty { raw["location"] = .string(place) }
        if let notes, !notes.isEmpty { raw["description"] = .string(notes) }
        if !guests.isEmpty {
            raw["attendees"] = try JSON(guests.map { Event.Attendee(email: $0.email, displayName: $0.name, responseStatus: $0.answer, me: $0.me ? true : nil) })
        }
        var event = try Event(raw.mapValues(\.withoutNulls))
        (event.calendar, event.account, event.color) = (calendar, PhoneCalendars.account, color)
        return event
    }
}

private extension JSON {
    var withoutNulls: JSON {
        guard case .object(let fields) = self else { return self }
        return .object(fields.filter { $0.value != .null })
    }
}
