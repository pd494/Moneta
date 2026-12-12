import ArgumentParser
import Foundation
import Moneta

let moneta = Moneta(backend: URL(string: ProcessInfo.processInfo.environment["MONETA_BACKEND"] ?? "http://localhost:8787")!)

struct Output: ParsableArguments {
    @Flag(help: "Print JSON.") var json = false

    func emit<T: Encodable>(_ value: T, _ lines: [String]) throws {
        if json { return print(try jsonText(value)) }
        for line in lines { print(textLine(line)) }
    }
}

func jsonText<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self).unicodeScalars
        .map { (0x7F...0x9F).contains($0.value) ? "\\u00" + String($0.value, radix: 16) : String($0) }.joined()
}

func textLine(_ text: String) -> String {
    printable(text).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\\n")
}

func field(_ text: String) -> String {
    text.replacingOccurrences(of: "\t", with: "\\t")
}

private func list(_ items: [String]) -> String {
    items.isEmpty ? "-" : items.joined(separator: ",")
}

extension CalendarListEntry {
    var line: String {
        let flags = [("primary", primary), ("selected", selected), ("hidden", hidden)].filter { $0.1 == true }.map(\.0)
        return [id, accessRole?.rawValue ?? "-", list(flags), colorId ?? "-", field(summaryOverride ?? summary)].joined(separator: "\t")
    }

    var details: [String] {
        [
            line,
            "timezone\t\(timeZone ?? "-")",
            "description\t\(field(description ?? "-"))",
            "colors\t\(backgroundColor ?? "-")\t\(foregroundColor ?? "-")",
            "reminders\t\(list((defaultReminders ?? []).map(\.text)))",
            "notifications\t\(list((notificationSettings?.notifications ?? []).map(\.type.rawValue)))",
        ]
    }
}

extension Contact {
    var line: String { [email, field(name ?? "-"), photo?.absoluteString ?? "-"].joined(separator: "\t") }
}

extension Issue {
    var line: String { [id, kind.rawValue, state, assignee ?? "-", url.absoluteString, field(title)].joined(separator: "\t") }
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
        [("calendar", calendar), ("event", event)].flatMap { kind, swatches in
            swatches.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }.map { "\(kind)\t\($0.key)\t\($0.value.background)\t\($0.value.foreground)" }
        }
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
}

extension Event {
    func line(in zone: TimeZone) -> String {
        let title = field(summary ?? "(no title)") + (status == "cancelled" ? " (cancelled" + (recurringEventId.map { " series " + $0 } ?? "") + ")" : "")
        return "\(id)\t\(start.text(in: zone))\t\(end.text(in: zone))\t\(title)"
    }
}

extension FreeTimes {
    func lines(in zone: TimeZone) -> [String] {
        slots.map { "free\t\($0.start.formatted(in: zone))\t\($0.end.formatted(in: zone))" }
            + unknown.sorted { $0.key < $1.key }.map { "unknown\t\($0.key)\t\($0.value)" }
    }
}

extension AgendaDay {
    func lines(in zone: TimeZone) -> [String] {
        [date] + events.map { "\t" + $0.line(in: zone) }
    }
}

extension Insights {
    var lines: [String] {
        func text(_ hours: Double) -> String { String(format: "%.2f", hours) }
        var lines = [
            "meetings\t\(text(meetingHours))", "1:1\t\(text(oneOnOneHours))", "3+ guests\t\(text(groupHours))",
            "focus\t\(text(focusHours))", "need to respond\t\(text(needResponseHours))",
        ]
        for (kind, shares) in [("color", colors), ("person", people)] {
            for share in shares { lines.append("\(kind)\t\(field(share.name))\t\(text(share.hours))") }
        }
        return lines
    }
}
