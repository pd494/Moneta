import Foundation

public struct CalendarDraft: Sendable, Hashable, Codable {
    public var name: String
    public var timeZone: TimeZone
    public var notes: String?
    public var location: String?

    public init(name: String, timeZone: TimeZone, notes: String? = nil, location: String? = nil) {
        self.name = name
        self.timeZone = timeZone
        self.notes = notes
        self.location = location
    }
}
