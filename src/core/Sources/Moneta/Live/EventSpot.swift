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

    var series: Substring { event.prefix { $0 != "_" } }
    var source: LoadedCalendars.Source { LoadedCalendars.Source(account: account, calendar: calendar) }
}

extension EventAlert {
    public var spot: EventSpot { EventSpot(event: event, calendar: calendar, account: account, start: start) }
}
