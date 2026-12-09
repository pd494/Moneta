public struct EventDraft: Sendable, Hashable {
    public var id: EventID?
    public var calendar: CalendarID
    public var title: String
    public var time: EventTime
    public var recurrence: Recurrence?
    public var kind: EventKind = .standard
    public var location: String?
    public var notes: String?
    public var attendees: [Attendee] = []
    public var guestPermissions = GuestPermissions()
    public var reminders: Reminders = .calendarDefault
    public var conference: Conference?
    public var appearance: Appearance = .calendarDefault
    public var visibility: Visibility = .calendarDefault
    public var availability: Availability = .busy
    public var attachments = AttachmentList()
    public var notify: GuestNotice = .externalOnly

    public init(calendar: CalendarID, title: String, time: EventTime) {
        self.calendar = calendar
        self.title = title
        self.time = time
    }
}
