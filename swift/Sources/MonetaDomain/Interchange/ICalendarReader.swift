import Foundation

struct ICalendarReader {
    private struct RawEvent {
        var properties: [ContentLine] = []
        var alarms: [[ContentLine]] = []

        func first(_ name: String) -> ContentLine? { properties.first { $0.name == name } }
    }

    private static let defaultTimedLength: TimeInterval = 3600
    private static let recurrenceNames: Set<String> = ["RRULE", "RDATE", "EXDATE"]

    let calendar: CalendarID
    let defaultZone: TimeZone

    func read(_ text: String) throws(InterchangeError) -> ImportReport {
        try ImportReport.checkSize(text)
        var events: [ImportedEvent] = []
        var skipped: [SkippedEntry] = []
        for (offset, raw) in try scan(ICSText.unfold(text)).enumerated() {
            do throws(InterchangeError) {
                events.append(try importedEvent(from: raw))
            } catch {
                skipped.append(SkippedEntry(position: offset + 1, reason: error))
            }
        }
        return ImportReport(events: events, skipped: skipped)
    }

    private func scan(_ lines: [String]) throws(InterchangeError) -> [RawEvent] {
        var stack: [String] = []
        var finished: [RawEvent] = []
        var event: RawEvent?
        var alarm: [ContentLine]?
        guard lines.first?.uppercased() == "BEGIN:VCALENDAR" else { throw .notACalendar }
        for line in lines {
            guard let content = ContentLine(line) else { throw .malformedLine(line) }
            switch content.name {
            case "BEGIN":
                let component = content.value.uppercased()
                stack.append(component)
                if component == "VEVENT", stack.count == 2 { event = RawEvent() }
                if component == "VALARM", event != nil { alarm = [] }
            case "END":
                let component = content.value.uppercased()
                guard stack.last == component else { throw .unterminatedComponent(stack.last ?? component) }
                stack.removeLast()
                if component == "VALARM", let finishedAlarm = alarm {
                    event?.alarms.append(finishedAlarm)
                    alarm = nil
                }
                if component == "VEVENT", let finishedEvent = event {
                    finished.append(finishedEvent)
                    event = nil
                }
            default:
                if alarm != nil {
                    alarm?.append(content)
                } else if stack.last == "VEVENT" {
                    event?.properties.append(content)
                }
            }
        }
        if let open = stack.last { throw .unterminatedComponent(open) }
        return finished
    }

    private func importedEvent(from raw: RawEvent) throws(InterchangeError) -> ImportedEvent {
        guard raw.first("RECURRENCE-ID") == nil else { throw .recurrenceOverride }
        let statusText = raw.first("STATUS")?.value.uppercased()
        guard statusText != "CANCELLED" else { throw .cancelled }
        guard let start = raw.first("DTSTART") else { throw .missingField("DTSTART") }
        let time = try eventTime(start: start, end: raw.first("DTEND"), duration: raw.first("DURATION"))

        var draft = EventDraft(calendar: calendar, title: raw.first("SUMMARY")?.text ?? "", time: time)
        draft.notes = raw.first("DESCRIPTION")?.text
        draft.location = raw.first("LOCATION")?.text
        draft.availability = raw.first("TRANSP")?.value.uppercased() == "TRANSPARENT" ? .free : .busy
        draft.visibility = visibility(raw.first("CLASS")?.value)
        draft.attendees = raw.properties.filter { $0.name == "ATTENDEE" }.compactMap(attendee)
        let recurrenceLines = raw.properties.filter { Self.recurrenceNames.contains($0.name) }.map(\.raw)
        if !recurrenceLines.isEmpty {
            draft.recurrence = try translating { () throws(DomainError) in try RFC5545.parse(recurrenceLines, start: time) }
        }
        let reminders = raw.alarms.compactMap(reminder)
        if !reminders.isEmpty {
            draft.reminders = .custom(try translating { () throws(DomainError) in
                try ReminderSet(Array(reminders.prefix(ReminderSet.maximumCount)))
            })
        }
        return ImportedEvent(
            uid: raw.first("UID")?.value,
            draft: draft,
            status: statusText == "TENTATIVE" ? .tentative : .confirmed,
            organizer: raw.first("ORGANIZER").flatMap(attendee).map { Person(email: $0.email, name: $0.name) }
        )
    }

    private func eventTime(start: ContentLine, end: ContentLine?, duration: ContentLine?) throws(InterchangeError) -> EventTime {
        let startText = start.value.uppercased()
        let length = duration.flatMap { ICSDuration.seconds($0.value) }
        if start.parameters["VALUE"]?.uppercased() == "DATE" || RecurrenceDateText.isDay(startText) {
            guard let first = RecurrenceDateText.parseDay(startText) else { throw .invalidValue(field: "DTSTART", value: start.value) }
            var endExclusive = first.adding(days: max(1, ((length ?? 0) + 86_399) / 86_400))
            if let end {
                guard let day = RecurrenceDateText.parseDay(end.value.uppercased()) else {
                    throw .invalidValue(field: "DTEND", value: end.value)
                }
                endExclusive = day
            }
            return .allDay(try translating { () throws(DomainError) in try DayRange(first: first, endExclusive: endExclusive) })
        }

        let startZone = try zone(of: start, fallback: defaultZone)
        guard let startInstant = RecurrenceDateText.parseDateTime(startText, floatingZone: startZone) else {
            throw .invalidValue(field: "DTSTART", value: start.value)
        }
        var endZone = startZone
        var endInstant = startInstant + TimeInterval(length ?? Int(Self.defaultTimedLength))
        if let end {
            endZone = try zone(of: end, fallback: startZone)
            guard let parsed = RecurrenceDateText.parseDateTime(end.value.uppercased(), floatingZone: endZone) else {
                throw .invalidValue(field: "DTEND", value: end.value)
            }
            endInstant = parsed
        }
        return .timed(try translating { () throws(DomainError) in
            try TimedRange(start: startInstant, end: endInstant, startZone: startZone, endZone: endZone)
        })
    }

    private func zone(of line: ContentLine, fallback: TimeZone) throws(InterchangeError) -> TimeZone {
        if let identifier = line.parameters["TZID"] {
            guard let zone = TimeZone(identifier: identifier) else { throw .unknownTimeZone(identifier) }
            return zone
        }
        return line.value.uppercased().hasSuffix("Z") ? .gmt : fallback
    }

    private func visibility(_ value: String?) -> Visibility {
        switch value?.uppercased() {
        case "PUBLIC": .public
        case "PRIVATE": .private
        case "CONFIDENTIAL": .confidential
        default: .calendarDefault
        }
    }

    private func attendee(from line: ContentLine) -> Attendee? {
        let address = line.value.lowercased().hasPrefix("mailto:") ? String(line.value.dropFirst(7)) : line.value
        guard let email = EmailAddress(address) else { return nil }
        let answer: Response.Answer = switch line.parameters["PARTSTAT"]?.uppercased() {
        case "ACCEPTED": .accepted
        case "DECLINED": .declined
        case "TENTATIVE": .tentative
        default: .needsAction
        }
        return Attendee(
            email: email,
            name: line.parameters["CN"],
            response: Response(answer),
            isOptional: line.parameters["ROLE"]?.uppercased() == "OPT-PARTICIPANT",
            isResource: line.parameters["CUTYPE"]?.uppercased() == "RESOURCE"
        )
    }

    private func reminder(from properties: [ContentLine]) -> Reminder? {
        guard let trigger = properties.first(where: { $0.name == "TRIGGER" }),
              trigger.parameters["VALUE"]?.uppercased() != "DATE-TIME",
              trigger.parameters["RELATED"]?.uppercased() != "END",
              let seconds = ICSDuration.seconds(trigger.value), seconds <= 0 else { return nil }
        let method: Reminder.Method = properties.first { $0.name == "ACTION" }?.value.uppercased() == "EMAIL" ? .email : .popup
        return try? Reminder(method, minutesBefore: -seconds / 60)
    }
}
