import Foundation

package struct EventFilter {
    let who: String?
    let place: String?
    let without: String?

    package init(who: String? = nil, place: String? = nil, without: String? = nil) {
        self.who = who == "" ? nil : who
        self.place = place == "" ? nil : place
        self.without = without == "" ? nil : without
    }

    package func matches(_ event: Event) -> Bool {
        if let who {
            var names = [event.organizer?.email, event.organizer?.displayName]
            for guest in event.attendees ?? [] { names += [guest.email, guest.displayName] }
            if !names.contains(where: { contains($0, who) }) { return false }
        }
        if let place, !contains(event.location, place) { return false }
        if let without, [event.summary, event.description, event.location].contains(where: { contains($0, without) }) { return false }
        return true
    }
}

private func contains(_ text: String?, _ part: String) -> Bool {
    text?.range(of: part, options: [.caseInsensitive, .diacriticInsensitive]) != nil
}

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

    package init(events: [Event], from: Date, to: Date, calendars entries: [CalendarListEntry], palette: Palette) {
        var oneOnOne: [Range<Date>] = []
        var group: [Range<Date>] = []
        var needResponse: [Range<Date>] = []
        var focus: [Range<Date>] = []
        var byColor: [String: [Range<Date>]] = [:]
        var byPerson: [String: [Range<Date>]] = [:]
        for event in events {
            guard case .moment(let start, _) = event.start, case .moment(let end, _) = event.end else { continue }
            if event.status == "cancelled" || event.declined || event.transparency == .free || event.eventType == .outOfOffice { continue }
            let first = max(start, from)
            let last = min(end, to)
            if first >= last { continue }
            let span = first..<last
            if event.eventType == .focusTime {
                focus.append(span)
                continue
            }
            let others = (event.attendees ?? []).filter { $0.me != true && $0.resource != true }
            if others.isEmpty || end.timeIntervalSince(start) >= 8 * 3600 { continue }
            switch event.myResponse {
            case .needsAction:
                needResponse.append(span)
                continue
            case .accepted:
                break
            default:
                continue
            }
            if others.count == 1 { oneOnOne.append(span) } else { group.append(span) }
            let color = event.colorId.flatMap { palette.event[$0]?.background } ?? entries.first { $0.id == event.calendar }?.backgroundColor ?? "default"
            byColor[color, default: []].append(span)
            if others.count > 15 { continue }
            for guest in others where guest.responseStatus != .declined { byPerson[guest.email.lowercased(), default: []].append(span) }
        }
        let meetings = hours(oneOnOne + group)
        meetingHours = meetings
        oneOnOneHours = hours(oneOnOne)
        groupHours = meetings - oneOnOneHours
        needResponseHours = hours(needResponse)
        focusHours = hours(focus + oneOnOne + group) - meetings
        colors = ranked(byColor)
        people = Array(ranked(byPerson).prefix(5))
    }
}

private extension Event {
    var myResponse: Response? {
        if let mine = attendees?.first(where: { $0.me == true }) { return mine.responseStatus ?? .needsAction }
        return organizer?.me == true ? .accepted : nil
    }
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
    spans.map { Insights.Share(name: $0.key, hours: hours($0.value)) }.sorted { ($1.hours, $0.name) < ($0.hours, $1.name) }
}

extension Moneta {
    package func insights(in ids: [String], from: Date?, to: Date?, zone: TimeZone) async throws -> Insights {
        let calendar = try await weekCalendar(in: zone)
        let week = calendar.dateInterval(of: .weekOfYear, for: .now)!
        let start = from ?? week.start
        let end = to ?? (from == nil ? week.end : calendar.adding(days: 7, to: start))
        let found = try await events(in: ids, from: start, to: end)
        return Insights(events: found, from: start, to: end, calendars: try await calendars(), palette: try await colors())
    }
}
