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
        let reminders = (defaultReminders ?? []).map { "\($0.method.rawValue):\($0.minutes)" }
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
        [id, start.text(in: zone), end.text(in: zone), summary ?? "(no title)"].joined(separator: "\t")
    }

    func lines(in zone: TimeZone) -> [String] {
        var lines = [
            "id\t\(id)",
            "calendar\t\(calendar ?? "-")",
            "title\t\(summary ?? "(no title)")",
            "start\t\(start.text(in: zone))\t\(start.zoneText)",
            "end\t\(end.text(in: zone))\t\(end.zoneText)",
        ]
        let optional = [
            ("status", status), ("location", location), ("description", description), ("recurringEventId", recurringEventId),
            ("iCalUID", iCalUID), ("link", htmlLink),
        ]
        for (name, value) in optional {
            if let value { lines.append("\(name)\t\(value)") }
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
