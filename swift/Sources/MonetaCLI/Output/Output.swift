import ArgumentParser
import Foundation
import Moneta

let moneta = Moneta(backend: URL(string: ProcessInfo.processInfo.environment["MONETA_BACKEND"] ?? "http://localhost:8787")!)

struct Output: ParsableArguments {
    @Flag(help: "Print JSON.") var json = false

    func emit<T: Encodable>(_ value: T, _ lines: [String]) throws {
        if !json {
            for line in lines { print(line) }
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }
}

private func oneLine(_ text: String) -> String {
    text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\\n").replacingOccurrences(of: "\t", with: "\\t")
}

private func list(_ items: [String]) -> String {
    items.isEmpty ? "-" : items.joined(separator: ",")
}

extension CalendarListEntry {
    var line: String {
        var flags: [String] = []
        if primary == true { flags.append("primary") }
        if selected == true { flags.append("selected") }
        if hidden == true { flags.append("hidden") }
        let columns = [id, accessRole?.rawValue ?? "-", list(flags), colorId ?? "-", summaryOverride ?? summary]
        return columns.joined(separator: "\t")
    }

    var details: [String] {
        let reminders = (defaultReminders ?? []).map(\.text)
        let notifications = (notificationSettings?.notifications ?? []).map(\.type.rawValue)
        return [
            line,
            "timezone\t\(timeZone ?? "-")",
            "description\t\(description ?? "-")",
            "colors\t\(backgroundColor ?? "-")\t\(foregroundColor ?? "-")",
            "reminders\t\(list(reminders))",
            "notifications\t\(list(notifications))",
        ]
    }
}

extension Contact {
    var line: String { [email, name ?? "-", photo?.absoluteString ?? "-"].joined(separator: "\t") }
}

extension Issue {
    var line: String { [id, kind.rawValue, state, assignee ?? "-", url.absoluteString, title].joined(separator: "\t") }
}

extension Reminder {
    var text: String { "\(method.rawValue):\(minutes)" }
}

extension Account {
    var line: String { [id, kind.rawValue, email, status].joined(separator: "\t") }
}

extension AclRule {
    var line: String { "\(id)\t\(role.rawValue)" }
}

extension Palette {
    var lines: [String] {
        var lines: [String] = []
        for (kind, swatches) in [("calendar", calendar), ("event", event)] {
            for (id, swatch) in swatches.sorted(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }) {
                lines.append("\(kind)\t\(id)\t\(swatch.background)\t\(swatch.foreground)")
            }
        }
        return lines
    }
}

extension FreeBusy {
    func lines(in zone: TimeZone) -> [String] {
        var lines: [String] = []
        for (id, entry) in calendars.sorted(by: { $0.key < $1.key }) {
            if let failure = entry.errors?.first {
                lines.append("\(id)\terror\t\(failure.reason)")
            } else if entry.busy.isEmpty {
                lines.append("\(id)\tfree")
            }
            for interval in entry.busy {
                lines.append("\(id)\tbusy\t\(interval.start.formatted(in: zone))\t\(interval.end.formatted(in: zone))")
            }
        }
        return lines
    }
}

extension Event.Time {
    func text(in zone: TimeZone) -> String {
        switch self {
        case .day(let day): day.text
        case .moment(let date, _): date.formatted(in: zone)
        }
    }

    var zoneText: String {
        if case .moment(_, let zone?) = self { zone } else { "-" }
    }
}

extension Event {
    func line(in zone: TimeZone) -> String {
        let title = oneLine(summary ?? "(no title)") + (status == "cancelled" ? " (cancelled)" : "")
        let columns = [id, start.text(in: zone), end.text(in: zone), title]
        return (done ? columns + ["done"] : columns).joined(separator: "\t")
    }

    func lines(in zone: TimeZone) -> [String] {
        var lines = [
            "id\t\(id)",
            "calendar\t\(calendar ?? "-")",
            "title\t\(oneLine(summary ?? "(no title)"))",
            "start\t\(start.text(in: zone))\t\(start.zoneText)",
            "end\t\(end.text(in: zone))\t\(end.zoneText)",
        ]
        let optional = [
            ("status", status), ("location", location.map(oneLine)), ("description", description.map(oneLine)), ("recurringEventId", recurringEventId),
            ("iCalUID", iCalUID), ("link", htmlLink), ("guestsCanModify", guestsCanModify.map { "\($0)" }),
            ("guestsCanInviteOthers", guestsCanInviteOthers.map { "\($0)" }), ("guestsCanSeeOtherGuests", guestsCanSeeOtherGuests.map { "\($0)" }),
            ("todo", extendedProperties?["shared"]?["monetaTodo"]), ("done", done ? "true" : nil),
        ]
        for (name, value) in optional {
            if let value { lines.append("\(name)\t\(value)") }
        }
        for guest in attendees ?? [] {
            var flags: [String] = []
            if guest.optional == true { flags.append("optional") }
            if guest.organizer == true { flags.append("organizer") }
            if guest.me == true { flags.append("you") }
            if let more = guest.additionalGuests, more > 0 { flags.append("+\(more)") }
            let name = oneLine(guest.displayName ?? "")
            let comment = oneLine(guest.comment ?? "")
            lines.append(["guest", guest.email, guest.responseStatus?.rawValue ?? "-", list(flags), name.isEmpty ? "-" : name, comment].joined(separator: "\t"))
        }
        if let hangoutLink { lines.append("meet\t\(hangoutLink)") }
        for attachment in attachments ?? [] {
            let title = oneLine(attachment.title ?? "")
            lines.append("attachment\t\(attachment.fileUrl)\t\(title.isEmpty ? "-" : title)")
        }
        if let reminders {
            let overrides = (reminders.overrides ?? []).map(\.text)
            lines.append("reminders\t\(reminders.useDefault ? "default" : list(overrides))")
        }
        if let colorId { lines.append("color\t\(colorId)") }
        if let visibility { lines.append("visibility\t\(visibility.rawValue)") }
        if let transparency { lines.append("availability\t\(transparency)") }
        if let eventType, eventType != .default { lines.append("type\t\(eventType.rawValue)") }
        for decline in [focusTimeProperties, outOfOfficeProperties] {
            guard let decline else { continue }
            lines.append("autoDecline\t\(decline.autoDeclineMode?.rawValue ?? "-")")
            if let message = decline.declineMessage { lines.append("declineMessage\t\(oneLine(message))") }
            if let status = decline.chatStatus { lines.append("chatStatus\t\(status.rawValue)") }
        }
        if let place = workingLocationProperties {
            lines.append("workingLocation\t\(place.type.rawValue)\t\(oneLine(place.officeLocation?.label ?? place.customLocation?.label ?? "-"))")
        }
        for rule in recurrence ?? [] { lines.append("recurrence\t\(rule)") }
        if let original = originalStartTime { lines.append("originalStart\t\(original.text(in: zone))") }
        return lines
    }
}

extension FreeTimes {
    func lines(in zone: TimeZone) -> [String] {
        var lines: [String] = []
        for slot in slots {
            lines.append("free\t\(slot.start.formatted(in: zone))\t\(slot.end.formatted(in: zone))")
        }
        for (id, reason) in unknown.sorted(by: { $0.key < $1.key }) {
            lines.append("unknown\t\(id)\t\(reason)")
        }
        return lines
    }
}

extension AgendaDay {
    func lines(in zone: TimeZone) -> [String] {
        var lines = [date]
        for event in events { lines.append("\t" + event.line(in: zone)) }
        return lines
    }
}
