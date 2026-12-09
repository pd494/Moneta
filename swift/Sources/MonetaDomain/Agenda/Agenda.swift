import Foundation

public struct Agenda: Sendable, Hashable {
    public let range: DateInterval
    public let occurrences: [Occurrence]
    public let dueTodos: [TodoItem]

    public init(range: DateInterval, occurrences: [Occurrence], dueTodos: [TodoItem] = []) {
        self.range = range
        self.occurrences = occurrences
        self.dueTodos = dueTodos
    }
}

public struct Occurrence: Sendable, Hashable, Identifiable {
    public let id: OccurrenceID
    public let event: Event
    public let time: EventTime
    public let calendar: CalendarEntry
    public let sync: SyncMark

    public init(id: OccurrenceID, event: Event, time: EventTime, calendar: CalendarEntry, sync: SyncMark) {
        self.id = id
        self.event = event
        self.time = time
        self.calendar = calendar
        self.sync = sync
    }
}

public enum SyncMark: String, Sendable, Hashable, Codable {
    case synced
    case pending
    case failed
}
