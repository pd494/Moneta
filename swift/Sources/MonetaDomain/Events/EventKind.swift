public enum EventKind: Sendable, Hashable, Codable {
    case standard
    case focusTime(FocusTime)
    case outOfOffice(OutOfOffice)
    case workingLocation(WorkingLocation)
    case birthday(Birthday)
    case fromGmail

    public enum Name: String, Sendable, Hashable, Codable, CaseIterable {
        case standard, focusTime, outOfOffice, workingLocation, birthday, fromGmail
    }

    public var name: Name {
        switch self {
        case .standard: .standard
        case .focusTime: .focusTime
        case .outOfOffice: .outOfOffice
        case .workingLocation: .workingLocation
        case .birthday: .birthday
        case .fromGmail: .fromGmail
        }
    }

    public var forcedAvailability: Availability? {
        switch self {
        case .focusTime, .outOfOffice: .busy
        case .workingLocation, .birthday: .free
        case .standard, .fromGmail: nil
        }
    }

    public var forcedVisibility: Visibility? {
        switch self {
        case .workingLocation: .public
        case .birthday: .private
        case .standard, .focusTime, .outOfOffice, .fromGmail: nil
        }
    }

    public var editableFields: Set<EventField> {
        switch self {
        case .standard: Set(EventField.allCases)
        case .focusTime, .outOfOffice: Set(EventField.allCases).subtracting([.availability])
        case .workingLocation: Set(EventField.allCases).subtracting([.availability, .visibility])
        case .birthday: [.title, .time, .reminders, .appearance]
        case .fromGmail: [.appearance, .reminders, .visibility, .availability, .status, .attendees, .todo]
        }
    }

    public func accepts(_ time: EventTime) -> Bool {
        switch (self, time) {
        case (.standard, _), (.fromGmail, _), (.focusTime, .timed), (.outOfOffice, .timed), (.workingLocation, .timed):
            true
        case (.workingLocation, .allDay(let days)), (.birthday, .allDay(let days)):
            days.dayCount == 1
        case (.focusTime, .allDay), (.outOfOffice, .allDay), (.birthday, .timed):
            false
        }
    }

    public var canBeCreated: Bool { self != .fromGmail }
    public var canMoveCalendars: Bool { self == .standard }
}

public enum EventField: String, Sendable, Hashable, Codable, CaseIterable {
    case title, time, kind, status, location, notes, attendees, guestPermissions
    case reminders, conference, appearance, visibility, availability, attachments, todo
    case recurrence
}
