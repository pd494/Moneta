import Foundation

public struct EventSpot: Codable, Hashable, Sendable {
    public let event: String
    public let calendar: String
    public let account: String?
    public let start: Date

    public init(event: String, calendar: String, account: String?, start: Date) {
        self.event = event
        self.calendar = calendar
        self.account = account
        self.start = start
    }

    public init(_ event: Event, in zone: TimeZone) {
        self.init(event: event.recurringEventId ?? event.id, calendar: event.calendar ?? "", account: event.account, start: (event.originalStartTime ?? event.start).instant(in: zone))
    }

    public init?(text: String) {
        guard let spot = try? JSONDecoder().decode(EventSpot.self, from: Data(text.utf8)) else { return nil }
        self = spot
    }

    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try! encoder.encode(self), as: UTF8.self)
    }

    var series: Substring { event.prefix { $0 != "_" } }
    var source: LoadedCalendars.Source { LoadedCalendars.Source(account: account, calendar: calendar) }
}

extension EventAlert {
    public var spot: EventSpot { EventSpot(event: event, calendar: calendar, account: account, start: start) }
}
