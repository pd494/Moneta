import Foundation

public struct WeekInsights: Sendable {
    public let meetingHours: Double
    public let previousMeetingHours: Double
    public let oneOnOneHours: Double
    public let groupHours: Double
    public let focusHours: Double
    public let meetingHoursByDay: [Double]
    public let calendars: [(id: String, hours: Double)]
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
        var spans: [String: [Range<Date>]] = [:]
        for event in week where event.otherGuests.isEmpty || event.myResponse == .accepted {
            guard let id = event.calendar, let span = event.busySpan(from: start, to: end) else { continue }
            spans[id, default: []].append(span)
        }
        self.calendars = Insights.ranked(spans).map { ($0.name, $0.hours) }
    }
}
