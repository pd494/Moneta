import Foundation

extension Event {
    var myResponse: Response? { myAnswer ?? (organizer?.me == true ? .accepted : nil) }

    public var otherGuests: [Attendee] { (attendees ?? []).filter { $0.me != true && $0.resource != true } }

    func busySpan(from: Date, to: Date) -> Range<Date>? {
        guard case .moment(let start, _) = start, case .moment(let end, _) = end else { return nil }
        if declined || transparency == .free || eventType == .outOfOffice { return nil }
        let first = max(start, from), last = min(end, to)
        return first < last ? first..<last : nil
    }
}

private let longestMeeting: TimeInterval = 8 * 3600
private let largestMeetingForPeople = 15
private let topPeople = 5

package struct Insights: Encodable {
    package struct Share: Encodable {
        package let name: String
        package let hours: Double
    }

    package let meetingHours: Double
    package let oneOnOneHours: Double
    package let groupHours: Double
    package let needResponseHours: Double
    package let focusHours: Double
    package let colors: [Share]
    package let people: [Share]

    package init(events: [Event], from: Date, to: Date, calendars: [CalendarListEntry], palette: Palette) throws {
        try self.init(events: events, from: from, to: to) { try Self.colorName(of: $0, calendars: calendars, palette: palette) }
    }

    init(events: [Event], from: Date, to: Date, color: (Event) throws -> String) rethrows {
        var oneOnOne: [Range<Date>] = []
        var group: [Range<Date>] = []
        var needResponse: [Range<Date>] = []
        var focus: [Range<Date>] = []
        var byColor: [String: [Range<Date>]] = [:]
        var byPerson: [String: [Range<Date>]] = [:]
        for event in events {
            guard let span = event.busySpan(from: from, to: to) else { continue }
            if event.eventType == .focusTime {
                focus.append(span)
                continue
            }
            let others = event.otherGuests
            let length = event.end.instant(in: .gmt).timeIntervalSince(event.start.instant(in: .gmt))
            if others.isEmpty || length >= longestMeeting { continue }
            let response = event.myResponse
            if response == .needsAction { needResponse.append(span) }
            if response != .accepted { continue }
            if others.count == 1 { oneOnOne.append(span) } else { group.append(span) }
            byColor[try color(event), default: []].append(span)
            if others.count > largestMeetingForPeople { continue }
            for guest in others where guest.responseStatus != .declined { byPerson[guest.email.lowercased(), default: []].append(span) }
        }
        meetingHours = Self.hours(oneOnOne + group)
        oneOnOneHours = Self.hours(oneOnOne)
        groupHours = meetingHours - oneOnOneHours
        needResponseHours = Self.hours(needResponse)
        focusHours = Self.hours(focus + oneOnOne + group) - meetingHours
        colors = Self.ranked(byColor)
        people = Array(Self.ranked(byPerson).prefix(topPeople))
    }

    private static func colorName(of event: Event, calendars: [CalendarListEntry], palette: Palette) throws -> String {
        if let id = event.colorId {
            guard let color = palette.event[id]?.background else { throw HTTPError(502, "unknown event color \(id)") }
            return color
        }
        guard let color = calendars.first(where: { $0.id == event.calendar })?.backgroundColor else {
            throw HTTPError(404, "the calendar \(event.calendar ?? "-") is not in your calendar list")
        }
        return color
    }

    static func hours(_ spans: [Range<Date>]) -> Double {
        var total = 0.0
        var covered = Date.distantPast
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let start = max(span.lowerBound, covered)
            if span.upperBound > start {
                total += span.upperBound.timeIntervalSince(start)
                covered = span.upperBound
            }
        }
        return total / 3600
    }

    static func ranked(_ spans: [String: [Range<Date>]]) -> [Insights.Share] {
        let shares = spans.map { Insights.Share(name: $0.key, hours: hours($0.value)) }
        return shares.sorted { first, second in
            if first.hours != second.hours { return first.hours > second.hours }
            return first.name < second.name
        }
    }
}

package struct TimeInsights: Sendable {
    let calendars: Calendars
    let events: Events

    package func report(in ids: [String], from: Date?, to: Date?, zone: TimeZone) async throws -> Insights {
        let calendar = try await calendars.weekCalendar(in: zone)
        let week = calendar.dateInterval(of: .weekOfYear, for: .now)!
        let start = from ?? to.map { calendar.adding(days: -7, to: $0) } ?? week.start
        let end = to ?? (from == nil ? week.end : calendar.adding(days: 7, to: start))
        let entries = try await calendars.list()
        let primary = entries.first { $0.primary == true }?.id
        let resolved = try ids.map { id in
            guard id == "primary" else { return id }
            guard let primary else { throw HTTPError(404, "no primary calendar") }
            return primary
        }
        let found = try await events.list(in: resolved, from: start, to: end)
        return try Insights(events: found, from: start, to: end, calendars: entries, palette: try await calendars.colors())
    }
}
