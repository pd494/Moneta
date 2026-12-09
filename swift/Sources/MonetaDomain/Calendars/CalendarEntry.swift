import Foundation

public struct CalendarEntry: Sendable, Hashable, Codable, Identifiable {
    public let id: CalendarID
    public var name: String
    public var timeZone: TimeZone
    public let access: AccessRole
    public let isPrimary: Bool

    public init(id: CalendarID, name: String, timeZone: TimeZone, access: AccessRole, isPrimary: Bool) {
        self.id = id
        self.name = name
        self.timeZone = timeZone
        self.access = access
        self.isPrimary = isPrimary
    }
}

public enum AccessRole: String, Sendable, Hashable, Codable, CaseIterable {
    case freeBusyReader, reader, writer, owner

    public var canEditEvents: Bool { self == .writer || self == .owner }
}
