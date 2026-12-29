import Foundation

public struct LiveEvent: Codable, Hashable, Sendable, Identifiable {
    private static let mostText = 240
    private static let mostLink = 1500
    private static let shortMove: TimeInterval = 4 * 3600

    public let spot: EventSpot
    public let title: String
    public let end: Date
    public let color: String?
    public let place: String?
    public let call: URL?
    public let todo: String?

    public var id: String { [spot.account ?? "", spot.calendar, spot.event, "\(Int(spot.start.timeIntervalSince1970))"].joined(separator: "|") }
    public var start: Date { spot.start }
    public var isTodo: Bool { todo != nil }
    public var priority: Double { start.timeIntervalSinceReferenceDate }

    public init(spot: EventSpot, title: String, end: Date, color: String? = nil, place: String? = nil, call: URL? = nil, todo: String? = nil) {
        self.spot = spot
        self.title = Self.fitting(title)
        self.end = end
        self.color = color
        self.place = place.map(Self.fitting)
        self.call = call.flatMap { $0.absoluteString.utf8.count <= Self.mostLink ? $0 : nil }
        self.todo = todo
    }

    private static func fitting(_ text: String) -> String {
        var text = text
        while text.utf8.count > mostText { text.removeLast() }
        return text
    }

    public func moved(in events: [LiveEvent], at now: Date) -> LiveEvent? {
        guard end > now else { return nil }
        return events.first { event in
            event.spot.series == spot.series && event.spot.source == spot.source
                && event.start != start && abs(event.start.timeIntervalSince(start)) <= Self.shortMove
        }
    }
}

public struct LiveChoices: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case all, calls, none
    }

    private static let longest: TimeInterval = 12 * 3600

    public var kind = Kind.all
    public var minutesBefore = 15
    public var showsTitle = false
    public var tapJoins = false
    public var hidden: Set<String> = []

    public init() {}

    public func appears(_ event: LiveEvent) -> Date { event.start - TimeInterval(minutesBefore * 60) }

    public func front(of picked: [LiveEvent], at now: Date) -> LiveEvent? {
        picked.filter { appears($0) <= now }.max { $0.priority < $1.priority } ?? picked.first
    }

    public func allows(_ event: LiveEvent) -> Bool {
        (kind == .all || kind == .calls && event.call != nil) && !hidden.contains(event.spot.calendar)
    }

    public func pick(_ limit: Int, of events: [LiveEvent], at now: Date) -> [LiveEvent] {
        events
            .filter { $0.end > now && $0.end > $0.start && $0.end.timeIntervalSince($0.start) <= Self.longest && allows($0) }
            .sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
            .prefix(limit).map(\.self)
    }
}
