import Foundation

private let dayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
private let positions = [1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"]
private let shortestMonth = 28
private let utc = Calendar.gregorian(.gmt)

struct OutlookRecurrence: Equatable {
    let pattern: JSON
    let range: JSON

    init?(_ json: JSON?) {
        guard let pattern = json?["pattern"], let range = json?["range"] else { return nil }
        self.pattern = pattern
        self.range = range
    }

    init(rule: String, placement: Placement) throws {
        let parts = Self.parts(of: rule)
        let refused = HTTPError(400, "Outlook cannot repeat an event with \(rule)", reason: "invalid", provider: "Outlook")
        let supported: Set = ["FREQ", "INTERVAL", "COUNT", "UNTIL", "WKST", "BYDAY", "BYMONTHDAY", "BYMONTH", "BYSETPOS"]
        guard supported.isSuperset(of: parts.keys) else { throw refused }

        let start = placement.wall(placement.start)
        let weekdays = parts["BYDAY"] ?? []
        let codes = weekdays.map { String($0.suffix(2)) }
        let ordinals = weekdays.map { Int($0.dropLast(2)) }
        let monthDays = (parts["BYMONTHDAY"] ?? []).compactMap(Int.init)
        let months = (parts["BYMONTH"] ?? []).compactMap(Int.init)
        let setPositions = (parts["BYSETPOS"] ?? []).compactMap(Int.init)
        let interval = parts["INTERVAL"]?.first.flatMap(Int.init) ?? 1
        guard interval > 0, codes.allSatisfy(weekdayCodes.contains) else { throw refused }
        var pattern: [String: JSON] = ["interval": .number(Double(interval))]

        func repeatOnWeekdays(_ codes: [String]) {
            pattern["type"] = .string("weekly")
            pattern["daysOfWeek"] = Self.days(codes)
            pattern["firstDayOfWeek"] = Self.days(parts["WKST"] ?? ["MO"])[0]
        }

        let frequency = parts["FREQ"]?.first
        switch frequency {
        case "DAILY", "WEEKLY":
            guard monthDays.isEmpty, months.isEmpty, setPositions.isEmpty, ordinals.allSatisfy({ $0 == nil }) else { throw refused }
            if frequency == "WEEKLY" {
                repeatOnWeekdays(codes.isEmpty ? [weekdayCodes[utc.component(.weekday, from: start) - 1]] : codes)
            } else if codes.isEmpty {
                pattern["type"] = .string("daily")
            } else {
                guard interval == 1 else { throw refused }
                repeatOnWeekdays(codes)
            }
        case "MONTHLY", "YEARLY":
            let yearly = frequency == "YEARLY"
            guard months.count <= (yearly ? 1 : 0), !yearly || !months.isEmpty || weekdays.isEmpty && monthDays.isEmpty else { throw refused }
            if yearly { pattern["month"] = .number(Double(months.first ?? utc.component(.month, from: start))) }
            func repeatOnPosition(_ position: Int?, of codes: [String]) throws {
                guard let index = position.flatMap({ positions[$0] }) else { throw refused }
                pattern["type"] = .string(yearly ? "relativeYearly" : "relativeMonthly")
                pattern["index"] = .string(index)
                pattern["daysOfWeek"] = Self.days(codes)
            }
            if weekdays.count == 1, let ordinal = ordinals[0] {
                guard monthDays.isEmpty, setPositions.isEmpty else { throw refused }
                try repeatOnPosition(ordinal, of: codes)
            } else if !weekdays.isEmpty {
                guard monthDays.isEmpty, setPositions.count == 1, ordinals.allSatisfy({ $0 == nil }) else { throw refused }
                try repeatOnPosition(setPositions[0], of: codes)
            } else if monthDays == [-1], setPositions.isEmpty {
                try repeatOnPosition(-1, of: weekdayCodes)
            } else {
                let day = monthDays.last ?? utc.component(.day, from: start)
                let clamped = day > shortestMonth && monthDays == Array(shortestMonth...day) && setPositions == [-1]
                guard day > 0, clamped || monthDays.count <= 1 && setPositions.isEmpty else { throw refused }
                pattern["type"] = .string(yearly ? "absoluteYearly" : "absoluteMonthly")
                pattern["dayOfMonth"] = .number(Double(day))
            }
        default: throw refused
        }

        var range: [String: JSON] = [
            "type": .string("noEnd"), "startDate": .string(Self.date(start)), "recurrenceTimeZone": .string(OutlookZone.name(of: placement.zone)),
        ]
        if let count = parts["COUNT"]?.first {
            guard let count = Int(count), count > 0 else { throw refused }
            range["type"] = .string("numbered")
            range["numberOfOccurrences"] = .number(Double(count))
        } else if let until = parts["UNTIL"]?.first {
            guard let last = RepeatRules.dateLines("UNTIL", in: ["UNTIL:" + until], zone: placement.zone).first else { throw refused }
            let wall = placement.wall(last)
            let beforeItsClock = until.contains("T") && !placement.allDay && Self.clock(wall) < Self.clock(start)
            range["type"] = .string("endDate")
            range["endDate"] = .string(Self.date(beforeItsClock ? utc.adding(days: -1, to: wall) : wall))
        }
        self.pattern = .object(pattern)
        self.range = .object(range)
    }

    var json: JSON { ["pattern": pattern, "range": range] }

    var zone: TimeZone? { OutlookZone.zone(named: range["recurrenceTimeZone"]?.filled) }

    func rule(placement: Placement) throws -> String {
        let start = placement.wall(placement.start)
        let type = pattern["type"]?.string ?? ""
        let day = pattern["dayOfMonth"]?.whole ?? 0
        let month = pattern["month"]?.whole ?? 0
        let interval = pattern["interval"]?.whole ?? 1
        let codes = (pattern["daysOfWeek"]?.list ?? []).compactMap(Self.code).sorted { Self.fromMonday($0) < Self.fromMonday($1) }
        let weekStart = pattern["firstDayOfWeek"].flatMap(Self.code) ?? "SU"

        var parts: [String]
        switch type {
        case "daily": parts = ["FREQ=DAILY"]
        case "weekly": parts = ["FREQ=WEEKLY", "BYDAY=" + codes.joined(separator: ",")]
        case "absoluteMonthly": parts = ["FREQ=MONTHLY"] + Self.monthDay(day, longest: shortestMonth)
        case "relativeMonthly": parts = ["FREQ=MONTHLY"] + position(of: codes)
        case "absoluteYearly" where utc.component(.month, from: start) == month && utc.component(.day, from: start) == day && !(month == 2 && day == 29):
            parts = ["FREQ=YEARLY"]
        case "absoluteYearly": parts = ["FREQ=YEARLY", "BYMONTH=\(month)"] + Self.monthDay(day, longest: month == 2 ? shortestMonth : 31)
        case "relativeYearly": parts = ["FREQ=YEARLY", "BYMONTH=\(month)"] + position(of: codes)
        default: throw HTTPError(502, "unknown Outlook recurrence \(type)", provider: "Outlook")
        }

        var limits: [String] = []
        if let count = range["numberOfOccurrences"]?.whole, range["type"] == .string("numbered") { limits.append("COUNT=\(count)") }
        if let text = range["endDate"]?.string, range["type"] == .string("endDate"), let last = try? Date(text.prefix(10) + "T00:00:00Z", strategy: .iso8601) {
            limits.append("UNTIL=" + placement.compact(placement.instant(last + (placement.allDay ? 0 : 86_399))))
        }
        if interval > 1 { limits.append("INTERVAL=\(interval)") }
        if type == "weekly", interval > 1, weekStart != "MO" { limits.append("WKST=" + weekStart) }
        parts.insert(contentsOf: limits, at: 1)
        return "RRULE:" + parts.joined(separator: ";")
    }

    private func position(of codes: [String]) -> [String] {
        let position = positions.first { $0.value == pattern["index"]?.string }?.key ?? 1
        if codes.count == weekdayCodes.count, abs(position) == 1 { return ["BYMONTHDAY=\(position)"] }
        if codes.count == 1 { return ["BYDAY=\(position)\(codes[0])"] }
        return ["BYDAY=" + codes.joined(separator: ","), "BYSETPOS=\(position)"]
    }

    private static func monthDay(_ day: Int, longest: Int) -> [String] {
        if day <= longest { return ["BYMONTHDAY=\(day)"] }
        return ["BYMONTHDAY=" + (longest...day).map(String.init).joined(separator: ","), "BYSETPOS=-1"]
    }

    private static func parts(of rule: String) -> [String: [String]] {
        let pairs = rule.dropFirst("RRULE:".count).split(separator: ";").map { $0.split(separator: "=", maxSplits: 1) }
        return Dictionary(pairs.map { (String($0[0]), $0.count == 2 ? $0[1].split(separator: ",").map(String.init) : []) }) { $1 }
    }

    private static func days(_ codes: [String]) -> JSON {
        .array(codes.compactMap { weekdayCodes.firstIndex(of: $0) }.map { .string(dayNames[$0]) })
    }

    private static func code(_ day: JSON) -> String? {
        day.string.flatMap { dayNames.firstIndex(of: $0.lowercased()) }.map { weekdayCodes[$0] }
    }

    private static func fromMonday(_ code: String) -> Int { (weekdayCodes.firstIndex(of: code)! + 6) % 7 }

    private static func date(_ wall: Date) -> String { String(wall.formatted(.iso8601).prefix(10)) }

    private static func clock(_ wall: Date) -> TimeInterval { wall.timeIntervalSince(utc.startOfDay(for: wall)) }
}
