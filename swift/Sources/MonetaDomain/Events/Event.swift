public struct Event: Sendable, Hashable, Codable, Identifiable {
    public package(set) var id: EventID
    public private(set) var calendar: CalendarID
    public package(set) var role: EventRole
    public var title: String
    public var time: EventTime
    public var kind: EventKind
    public var status: EventStatus
    public var location: String?
    public var notes: String?
    public var organizer: Person?
    public var attendees: [Attendee]
    public var guestPermissions: GuestPermissions
    public var reminders: Reminders
    public var conference: Conference?
    public var appearance: Appearance
    public var visibility: Visibility
    public var availability: Availability
    public var attachments: AttachmentList
    public var todo: TodoLink?

    public init(
        id: EventID,
        calendar: CalendarID,
        role: EventRole = .single,
        title: String,
        time: EventTime,
        kind: EventKind = .standard,
        status: EventStatus = .confirmed,
        location: String? = nil,
        notes: String? = nil,
        organizer: Person? = nil,
        attendees: [Attendee] = [],
        guestPermissions: GuestPermissions = GuestPermissions(),
        reminders: Reminders = .calendarDefault,
        conference: Conference? = nil,
        appearance: Appearance = .calendarDefault,
        visibility: Visibility = .calendarDefault,
        availability: Availability = .busy,
        attachments: AttachmentList = AttachmentList(),
        todo: TodoLink? = nil
    ) {
        self.id = id
        self.calendar = calendar
        self.role = role
        self.title = title
        self.time = time
        self.kind = kind
        self.status = status
        self.location = location
        self.notes = notes
        self.organizer = organizer
        self.attendees = attendees
        self.guestPermissions = guestPermissions
        self.reminders = reminders
        self.conference = conference
        self.appearance = appearance
        self.visibility = visibility
        self.availability = availability
        self.attachments = attachments
        self.todo = todo
    }
}

extension Event {
    public func moved(to calendar: CalendarID) -> Event {
        var copy = self
        copy.calendar = calendar
        return copy
    }
}

public enum EventStatus: String, Sendable, Hashable, Codable { case confirmed, tentative }

public enum Visibility: String, Sendable, Hashable, Codable { case calendarDefault, `public`, `private`, confidential }

public enum Availability: String, Sendable, Hashable, Codable { case busy, free }
