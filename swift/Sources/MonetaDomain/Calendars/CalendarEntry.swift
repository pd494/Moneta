import Foundation

public struct CalendarEntry: Sendable, Hashable, Codable, Identifiable {
    public let id: CalendarID
    public var name: String
    public var notes: String?
    public var location: String?
    public var timeZone: TimeZone
    public var color: CalendarColor?
    public var isHidden: Bool
    public var isSelected: Bool
    public var defaultReminders: [Reminder]
    public var notifications: Set<CalendarNotice>
    public private(set) var access: AccessRole
    public let isPrimary: Bool

    public init(
        id: CalendarID,
        name: String,
        timeZone: TimeZone,
        access: AccessRole,
        isPrimary: Bool,
        notes: String? = nil,
        location: String? = nil,
        color: CalendarColor? = nil,
        isHidden: Bool = false,
        isSelected: Bool = true,
        defaultReminders: [Reminder] = [],
        notifications: Set<CalendarNotice> = []
    ) {
        self.id = id
        self.name = name
        self.notes = notes
        self.location = location
        self.timeZone = timeZone
        self.color = color
        self.isHidden = isHidden
        self.isSelected = isSelected
        self.defaultReminders = defaultReminders
        self.notifications = notifications
        self.access = access
        self.isPrimary = isPrimary
    }

    public init(_ draft: CalendarDraft, id: CalendarID) {
        self.init(
            id: id, name: draft.name, timeZone: draft.timeZone, access: .owner, isPrimary: false,
            notes: draft.notes, location: draft.location
        )
    }

    public func with(access: AccessRole) -> CalendarEntry {
        var copy = self
        copy.access = access
        return copy
    }
}

public enum AccessRole: String, Sendable, Hashable, Codable, CaseIterable {
    case freeBusyReader, reader, writer, owner

    public var canEditEvents: Bool { self == .writer || self == .owner }
}
