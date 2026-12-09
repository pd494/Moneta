import Foundation

public struct RecurringSeries: Sendable, Hashable {
    public let id: EventID
    public let first: EventTime
    public let recurrence: Recurrence
    public let zone: TimeZone

    public init(id: EventID, first: EventTime, recurrence: Recurrence, zone: TimeZone) {
        self.id = id
        self.first = first
        self.recurrence = recurrence
        self.zone = zone
    }
}

public struct SeriesOccurrence: Sendable, Hashable {
    public let key: OccurrenceKey
    public let time: EventTime

    public init(key: OccurrenceKey, time: EventTime) {
        self.key = key
        self.time = time
    }
}

public enum OccurrenceOverride: Sendable, Hashable {
    case cancelled
    case takesPlace(EventTime)
}
