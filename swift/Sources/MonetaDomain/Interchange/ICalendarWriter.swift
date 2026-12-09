import Foundation

struct ICalendarWriter {
    let stamp: Date

    func write(_ events: [Event], calendarName: String) -> String {
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Moneta//Moneta Calendar//EN",
            "CALSCALE:GREGORIAN",
            "X-WR-CALNAME:" + ICSText.escape(calendarName),
        ]
        for event in events { lines += eventLines(event) }
        lines.append("END:VCALENDAR")
        return lines.flatMap(ICSText.fold).map { $0 + "\r\n" }.joined()
    }

    private func eventLines(_ event: Event) -> [String] {
        var lines = ["BEGIN:VEVENT", "UID:" + uid(of: event), dateTime("DTSTAMP", stamp, zone: .gmt)]
        lines += timeLines(event.time)
        switch event.role {
        case .single: break
        case .series(let recurrence): lines += RFC5545.format(recurrence, start: event.time)
        case .exception(_, let originalStart): lines.append(recurrenceID(originalStart, in: event.time))
        }
        lines.append("SUMMARY:" + ICSText.escape(event.title))
        if let notes = event.notes { lines.append("DESCRIPTION:" + ICSText.escape(notes)) }
        if let location = event.location { lines.append("LOCATION:" + ICSText.escape(location)) }
        lines.append("STATUS:" + (event.status == .tentative ? "TENTATIVE" : "CONFIRMED"))
        lines.append("TRANSP:" + (event.availability == .free ? "TRANSPARENT" : "OPAQUE"))
        if let classification = classification(event.visibility) { lines.append("CLASS:" + classification) }
        if let organizer = event.organizer {
            lines.append("ORGANIZER" + parameters(["CN": organizer.name]) + ":mailto:" + organizer.email.rawValue)
        }
        lines += event.attendees.map(attendeeLine)
        if case .custom(let reminders) = event.reminders {
            for reminder in reminders.items { lines += alarmLines(reminder, event: event) }
        }
        lines.append("END:VEVENT")
        return lines
    }

    private func uid(of event: Event) -> String {
        if case .exception(let master, _) = event.role { return master.rawValue }
        return event.id.rawValue
    }

    private func timeLines(_ time: EventTime) -> [String] {
        switch time {
        case .allDay(let days):
            ["DTSTART;VALUE=DATE:" + RecurrenceDateText.format(days.first), "DTEND;VALUE=DATE:" + RecurrenceDateText.format(days.endExclusive)]
        case .timed(let range):
            [dateTime("DTSTART", range.start, zone: range.startZone), dateTime("DTEND", range.end, zone: range.endZone)]
        }
    }

    private func recurrenceID(_ original: OriginalStart, in time: EventTime) -> String {
        switch original {
        case .day(let day): "RECURRENCE-ID;VALUE=DATE:" + RecurrenceDateText.format(day)
        case .instant(let instant):
            if case .timed(let range) = time { dateTime("RECURRENCE-ID", instant, zone: range.startZone) } else { dateTime("RECURRENCE-ID", instant, zone: .gmt) }
        }
    }

    private func dateTime(_ name: String, _ instant: Date, zone: TimeZone) -> String {
        zone == .gmt
            ? "\(name):\(RecurrenceDateText.formatUTC(instant))"
            : "\(name);TZID=\(zone.identifier):\(RecurrenceDateText.format(instant, in: zone))"
    }

    private func classification(_ visibility: Visibility) -> String? {
        switch visibility {
        case .calendarDefault: nil
        case .public: "PUBLIC"
        case .private: "PRIVATE"
        case .confidential: "CONFIDENTIAL"
        }
    }

    private func attendeeLine(_ attendee: Attendee) -> String {
        let answers: [Response.Answer: String] = [.needsAction: "NEEDS-ACTION", .accepted: "ACCEPTED", .tentative: "TENTATIVE", .declined: "DECLINED"]
        let head = parameters([
            "CUTYPE": attendee.isResource ? "RESOURCE" : nil,
            "ROLE": attendee.isOptional ? "OPT-PARTICIPANT" : nil,
            "PARTSTAT": answers[attendee.response.answer],
            "CN": attendee.name,
        ])
        return "ATTENDEE" + head + ":mailto:" + attendee.email.rawValue
    }

    private func alarmLines(_ reminder: Reminder, event: Event) -> [String] {
        var lines = ["BEGIN:VALARM", "ACTION:" + (reminder.method == .email ? "EMAIL" : "DISPLAY"), "DESCRIPTION:Reminder"]
        if reminder.method == .email {
            lines.append("SUMMARY:" + ICSText.escape(event.title))
            if let organizer = event.organizer { lines.append("ATTENDEE:mailto:" + organizer.email.rawValue) }
        }
        lines += ["TRIGGER:-PT\(reminder.minutesBefore)M", "END:VALARM"]
        return lines
    }

    private func parameters(_ values: KeyValuePairs<String, String?>) -> String {
        var text = ""
        for (name, value) in values {
            guard let value else { continue }
            let safe = value.replacingOccurrences(of: "\"", with: "'")
            let needsQuotes = safe.contains { ",;:".contains($0) }
            text += ";\(name)=" + (needsQuotes ? "\"\(safe)\"" : safe)
        }
        return text
    }
}
