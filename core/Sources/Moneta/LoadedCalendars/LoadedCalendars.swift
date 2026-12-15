import Foundation

public struct LoadedCalendars: Codable, Sendable {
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
}
