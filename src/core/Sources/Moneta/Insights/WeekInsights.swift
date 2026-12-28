import Foundation

public struct WeekInsights: Sendable {
    public struct Slice: Sendable, Identifiable {
        public let id: String
        public let calendar: String?
        public let colorId: String?
        public let color: String?
        public let hours: Double
    }

    public let meetingHours: Double
    public let previousMeetingHours: Double
    public let oneOnOneHours: Double
    public let groupHours: Double
    public let focusHours: Double
    public let meetingHoursByDay: [Double]
    public let slices: [Slice]
    public let people: [(email: String, hours: Double)]

    public init(_ occurrences: Occurrences, days: [Date], calendar: Calendar, calendars: Set<String>) {
        func events(from: Date, to: Date) -> [Event] {
            occurrences.occurrences(in: DateInterval(start: from, end: to)).map(occurrences.event).filter { calendars.contains($0.calendar ?? "") }
        }
        func insights(_ events: [Event], from: Date, to: Date) -> Insights {
            Insights(events: events, from: from, to: to) { _ in "" }
        }
        let start = days[0], end = calendar.adding(days: 1, to: days.last!)
        let previous = calendar.adding(days: -days.count, to: start)
        let week = events(from: start, to: end)
        let total = insights(week, from: start, to: end)
        meetingHours = total.meetingHours
        previousMeetingHours = insights(events(from: previous, to: start), from: previous, to: start).meetingHours
        oneOnOneHours = total.oneOnOneHours
        groupHours = total.groupHours
        focusHours = total.focusHours
        meetingHoursByDay = days.map { insights(week, from: $0, to: calendar.adding(days: 1, to: $0)).meetingHours }
        people = total.people.map { ($0.name, $0.hours) }
        slices = Self.slices(of: week, from: start, to: end)
    }

    private static func slices(of events: [Event], from: Date, to: Date) -> [Slice] {
        var spans: [String: [Range<Date>]] = [:]
        var samples: [String: Event] = [:]
        for event in events where event.otherGuests.isEmpty || event.myResponse == .accepted {
            guard let span = event.busySpan(from: from, to: to) else { continue }
            let key = event.colorId.map { "color \($0)" } ?? "\(event.calendar ?? "") \(event.color ?? "")"
            spans[key, default: []].append(span)
            samples[key] = event
        }
        return Insights.ranked(spans).map { share in
            let event = samples[share.name]
            return Slice(id: share.name, calendar: event?.calendar, colorId: event?.colorId, color: event?.color, hours: share.hours)
        }
    }
}
