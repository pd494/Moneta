import Foundation

extension Event {
    fileprivate var myResponse: Response? {
        if let mine = attendees?.first(where: { $0.me == true }) { return mine.responseStatus ?? .needsAction }
        return organizer?.me == true ? .accepted : nil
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

    package init(events: [Event], from: Date, to: Date, calendars entries: [CalendarListEntry], palette: Palette) throws {
        var oneOnOne: [Range<Date>] = []
        var group: [Range<Date>] = []
        var needResponse: [Range<Date>] = []
        var focus: [Range<Date>] = []
        var byColor: [String: [Range<Date>]] = [:]
        var byPerson: [String: [Range<Date>]] = [:]
        for event in events {
            guard case .moment(let start, _) = event.start, case .moment(let end, _) = event.end else { continue }
            if event.declined || event.transparency == .free || event.eventType == .outOfOffice { continue }
            let first = max(start, from)
            let last = min(end, to)
            if first >= last { continue }
            let span = first..<last
            if event.eventType == .focusTime {
                focus.append(span)
                continue
            }
            let others = (event.attendees ?? []).filter { $0.me != true && $0.resource != true }
            if others.isEmpty || end.timeIntervalSince(start) >= longestMeeting { continue }
            let response = event.myResponse
            if response == .needsAction { needResponse.append(span) }
            if response != .accepted { continue }
            if others.count == 1 { oneOnOne.append(span) } else { group.append(span) }
            byColor[try colorName(of: event, calendars: entries, palette: palette), default: []].append(span)
            if others.count > largestMeetingForPeople { continue }
            for guest in others where guest.responseStatus != .declined { byPerson[guest.email.lowercased(), default: []].append(span) }
        }
        meetingHours = hours(oneOnOne + group)
        oneOnOneHours = hours(oneOnOne)
        groupHours = meetingHours - oneOnOneHours
        needResponseHours = hours(needResponse)
        focusHours = hours(focus + oneOnOne + group) - meetingHours
        colors = ranked(byColor)
        people = Array(ranked(byPerson).prefix(topPeople))
    }
}

private func colorName(of event: Event, calendars: [CalendarListEntry], palette: Palette) throws -> String {
    if let id = event.colorId {
        guard let color = palette.event[id]?.background else { throw HTTPError(502, "unknown event color \(id)") }
        return color
    }
    guard let color = calendars.first(where: { $0.id == event.calendar })?.backgroundColor else {
        throw HTTPError(404, "the calendar \(event.calendar ?? "-") is not in your calendar list")
    }
    return color
}

private func hours(_ spans: [Range<Date>]) -> Double {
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

private func ranked(_ spans: [String: [Range<Date>]]) -> [Insights.Share] {
    let shares = spans.map { Insights.Share(name: $0.key, hours: hours($0.value)) }
    return shares.sorted { first, second in
        if first.hours != second.hours { return first.hours > second.hours }
        return first.name < second.name
    }
}

extension Moneta {
    package func insights(in ids: [String], from: Date?, to: Date?, zone: TimeZone) async throws -> Insights {
        let calendar = try await weekCalendar(in: zone)
        let week = calendar.dateInterval(of: .weekOfYear, for: .now)!
        let start = from ?? to.map { calendar.adding(days: -7, to: $0) } ?? week.start
        let end = to ?? (from == nil ? week.end : calendar.adding(days: 7, to: start))
        let entries = try await calendars()
        let primary = entries.first { $0.primary == true }!.id
        let found = try await events(in: ids.map { $0 == "primary" ? primary : $0 }, from: start, to: end)
        return try Insights(events: found, from: start, to: end, calendars: entries, palette: try await colors())
    }
}
