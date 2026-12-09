import Foundation

public enum RFC5545 {
    public static func parse(_ lines: [String], start: EventTime) throws(DomainError) -> Recurrence {
        var rule: Calendar.RecurrenceRule?
        var additions: [OriginalStart] = []
        var exclusions: [OriginalStart] = []
        for line in lines {
            let parsed = try ContentLine(line)
            switch parsed.name {
            case "RRULE":
                guard rule == nil else { throw .unsupportedRecurrencePart("multiple RRULE lines") }
                guard parsed.parameters.isEmpty else { throw .malformedRecurrence(line: line) }
                rule = try RecurrenceRuleText.parse(parsed.value, start: start, line: line)
            case "RDATE": additions += try dates(parsed, start: start)
            case "EXDATE": exclusions += try dates(parsed, start: start)
            default: throw .unsupportedRecurrencePart(parsed.name)
            }
        }
        return try Recurrence(rule: rule, additions: additions, exclusions: exclusions)
    }

    public static func format(_ recurrence: Recurrence, start: EventTime) -> [String] {
        var lines: [String] = []
        if let rule = recurrence.rule { lines.append("RRULE:" + RecurrenceRuleText.format(rule, start: start)) }
        lines += dateLines("RDATE", recurrence.additions, start: start)
        lines += dateLines("EXDATE", recurrence.exclusions, start: start)
        return lines
    }

    private struct ContentLine {
        let name: String
        let parameters: [String: String]
        let value: String

        init(_ line: String) throws(DomainError) {
            guard let colon = line.firstIndex(of: ":") else { throw .malformedRecurrence(line: line) }
            let head = line[..<colon].split(separator: ";", omittingEmptySubsequences: false)
            guard let name = head.first, !name.isEmpty, colon != line.index(before: line.endIndex) else {
                throw .malformedRecurrence(line: line)
            }
            var parameters: [String: String] = [:]
            for parameter in head.dropFirst() {
                let pair = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, !pair[1].isEmpty else { throw .malformedRecurrence(line: line) }
                guard parameters.updateValue(String(pair[1]), forKey: pair[0].uppercased()) == nil else {
                    throw .malformedRecurrence(line: line)
                }
            }
            self.name = name.uppercased()
            self.parameters = parameters
            self.value = String(line[line.index(after: colon)...])
        }
    }

    private static func dates(_ line: ContentLine, start: EventTime) throws(DomainError) -> [OriginalStart] {
        let part = line.name
        if let unknown = line.parameters.keys.first(where: { $0 != "TZID" && $0 != "VALUE" }) {
            throw .unsupportedRecurrencePart("\(part);\(unknown)")
        }
        let declared = line.parameters["VALUE"]?.uppercased()
        guard declared == nil || declared == "DATE" || declared == "DATE-TIME" else {
            throw .invalidRecurrenceValue(part: part, value: line.parameters["VALUE"] ?? "")
        }
        var result: [OriginalStart] = []
        for item in line.value.split(separator: ",", omittingEmptySubsequences: false) {
            let text = String(item).uppercased()
            let invalid = DomainError.invalidRecurrenceValue(part: part, value: text)
            let isDay = RecurrenceDateText.isDay(text)
            guard declared == nil || (declared == "DATE") == isDay else { throw invalid }
            switch start {
            case .allDay:
                guard isDay, line.parameters["TZID"] == nil, let day = RecurrenceDateText.parseDay(text) else { throw invalid }
                result.append(.day(day))
            case .timed(let range):
                let zone = try zone(named: line.parameters["TZID"], fallback: range.startZone, part: part)
                guard !isDay, let instant = RecurrenceDateText.parseDateTime(text, floatingZone: zone) else { throw invalid }
                result.append(.instant(instant))
            }
        }
        return result
    }

    private static func zone(named identifier: String?, fallback: TimeZone, part: String) throws(DomainError) -> TimeZone {
        guard let identifier else { return fallback }
        guard let zone = TimeZone(identifier: identifier) else { throw .invalidRecurrenceValue(part: part, value: identifier) }
        return zone
    }

    private static func dateLines(_ name: String, _ values: [OriginalStart], start: EventTime) -> [String] {
        var days: [String] = []
        var instants: [String] = []
        let zone: TimeZone? = if case .timed(let range) = start { range.startZone } else { nil }
        for value in values {
            switch value {
            case .day(let day): days.append(RecurrenceDateText.format(day))
            case .instant(let instant):
                instants.append(zone.map { RecurrenceDateText.format(instant, in: $0) } ?? RecurrenceDateText.formatUTC(instant))
            }
        }
        var lines: [String] = []
        if !days.isEmpty { lines.append("\(name);VALUE=DATE:\(days.joined(separator: ","))") }
        if !instants.isEmpty {
            let parameter = zone.map { ";TZID=\($0.identifier)" } ?? ""
            lines.append("\(name)\(parameter):\(instants.joined(separator: ","))")
        }
        return lines
    }
}
