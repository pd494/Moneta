import Foundation

public enum QuickAddParser {
    public static func parse(
        _ text: String,
        now: Date,
        zone: TimeZone,
        calendars: [CalendarHint],
        defaultLength: Duration
    ) -> QuickAdd {
        let context = Context(text: text, now: now, zone: zone, calendars: calendars, defaultLength: defaultLength)
        let withEventParts = context.parse(allowingEventParts: true)
        if case .event = withEventParts.kind { return withEventParts }
        return context.parse(allowingEventParts: false)
    }

    private static let todoMarker = Pattern(#"(?:^\s*todo:\s*|#todo(?![\p{L}\p{N}_@/']))"#)
    private static let email = #"[\p{L}\p{N}._%+-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+"#
    private static let guestList = Pattern(
        #"with\s+(?<emails>\#(email)(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+|\s*&\s*)\#(email))*)"#
    )
    private static let emailAddress = Pattern(email)
    private static let conference = Pattern(#"\+meet(?![\p{L}\p{N}_@/'])"#)
    private static let calendarName = Pattern(#"@(?<name>[\p{L}\p{N}_.-]+)"#)
    private static let place = Pattern(#"at\s+(?<place>\S.*)"#)

    private struct Context {
        let text: String
        let now: Date
        let zone: TimeZone
        let calendars: [CalendarHint]
        let defaultLength: Duration

        func parse(allowingEventParts: Bool) -> QuickAdd {
            var scan = TextScan(text)
            let isMarkedTodo = scan.take(todoMarker, as: .todoMarker, parse: { _ in true }) != nil
            var guests: [EmailAddress] = []
            var conference: Conference?
            var calendar: CalendarHint?
            if allowingEventParts {
                guests = scan.take(guestList, as: .guests, parse: emails) ?? []
                conference = scan.take(QuickAddParser.conference, as: .conference) { _ in .requested(.googleMeet) }
                calendar = scan.take(calendarName, as: .calendar) { hint(named: $0.text("name")) }
            }
            let repeating = RepeatGrammar.scan(&scan)
            let fields = WhenGrammar.scan(&scan)
            let resolution = WhenResolver(now: now, zone: zone).resolve(fields, repeatingOn: repeating?.weekdays)
            let kind = kind(for: resolution, estimate: fields.length, isMarkedTodo: isMarkedTodo)
            var location: String?
            if allowingEventParts, case .event = kind { location = takeLocation(&scan) }
            return assemble(
                scan: scan, kind: kind, location: location, calendar: calendar,
                repeating: repeating, guests: guests, conference: conference
            )
        }

        private func takeLocation(_ scan: inout TextScan) -> String? {
            for run in scan.remainingRuns {
                if let found = scan.take(place, as: .location, within: run, parse: { $0.text("place")?.trimmingCharacters(in: .whitespaces) }) { return found }
            }
            return nil
        }

        private func kind(for resolution: WhenResolver.Resolution, estimate: Duration?, isMarkedTodo: Bool) -> QuickAdd.Kind {
            switch resolution {
            case .timed(let start, let end) where !isMarkedTodo:
                let finish = end ?? start + max(defaultLength.timeInterval, 60)
                guard let range = try? TimedRange(start: start, end: finish, zone: zone) else { return .todo(due: .at(start), estimate: estimate) }
                return .event(.timed(range))
            case .days(let range) where !isMarkedTodo:
                return .event(.allDay(range))
            case .timed(let start, _): return .todo(due: .at(start), estimate: estimate)
            case .days(let range): return .todo(due: .day(range.first), estimate: estimate)
            case .dateOnly(let day): return .todo(due: .day(day), estimate: estimate)
            case .none: return .todo(due: nil, estimate: estimate)
            }
        }

        private func assemble(
            scan: TextScan, kind: QuickAdd.Kind, location: String?, calendar: CalendarHint?,
            repeating: RepeatRule?, guests: [EmailAddress], conference: Conference?
        ) -> QuickAdd {
            let title = scan.remainingText
            let recurrence = repeating.flatMap { try? Recurrence(rule: $0.rule) }
            return QuickAdd(
                text: text, title: title, kind: kind, location: location, calendar: calendar,
                recurrence: recurrence, guests: guests, conference: conference,
                tokens: scan.tokens.sorted { $0.range.lowerBound < $1.range.lowerBound },
                command: title.isEmpty ? nil : command(
                    title: title, kind: kind, location: location, calendar: calendar,
                    recurrence: recurrence, guests: guests, conference: conference
                )
            )
        }

        private func command(
            title: String, kind: QuickAdd.Kind, location: String?, calendar: CalendarHint?,
            recurrence: Recurrence?, guests: [EmailAddress], conference: Conference?
        ) -> Command? {
            switch kind {
            case .event(let time):
                guard let target = calendar ?? calendars.first(where: \.isDefault) ?? calendars.first else { return nil }
                var draft = EventDraft(calendar: target.id, title: title, time: time)
                draft.recurrence = recurrence
                draft.location = location
                draft.attendees = guests.map { Attendee(email: $0) }
                draft.conference = conference
                return .event(.create(draft))
            case .todo(let due, let estimate):
                var draft = TodoDraft(title: title)
                draft.due = due
                draft.estimate = estimate
                draft.repeat = recurrence?.rule.map(TodoRepeat.schedule)
                return .todo(.create(draft))
            }
        }

        private func emails(_ match: TextScan.Match) -> [EmailAddress]? {
            guard let list = match.text("emails") else { return nil }
            let addresses = list.matches(of: emailAddress.regex).compactMap { EmailAddress(String(list[$0.range])) }
            return addresses.isEmpty ? nil : addresses
        }

        private func hint(named name: String?) -> CalendarHint? {
            guard let wanted = name.map(Self.normalized) else { return nil }
            return calendars.first { Self.normalized($0.name) == wanted }
                ?? calendars.first { Self.normalized($0.name).hasPrefix(wanted) }
        }

        private static func normalized(_ name: String) -> String {
            String(name.lowercased().filter { $0.isLetter || $0.isNumber })
        }
    }
}
