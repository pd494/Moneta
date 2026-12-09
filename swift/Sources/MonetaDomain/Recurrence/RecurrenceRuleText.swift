import Foundation

enum RecurrenceRuleText {
    typealias Rule = Calendar.RecurrenceRule

    private static let frequencies: [(code: String, frequency: Rule.Frequency)] = [
        ("MINUTELY", .minutely), ("HOURLY", .hourly), ("DAILY", .daily),
        ("WEEKLY", .weekly), ("MONTHLY", .monthly), ("YEARLY", .yearly),
    ]
    private static let weekdays: [(code: String, weekday: Locale.Weekday)] = [
        ("SU", .sunday), ("MO", .monday), ("TU", .tuesday), ("WE", .wednesday),
        ("TH", .thursday), ("FR", .friday), ("SA", .saturday),
    ]
    private static let knownParts: Set<String> = [
        "FREQ", "INTERVAL", "COUNT", "UNTIL", "BYDAY", "BYMONTHDAY", "BYMONTH",
        "BYYEARDAY", "BYWEEKNO", "BYHOUR", "BYMINUTE", "BYSETPOS", "WKST",
    ]
    private static let mondayFirstWeekday = 2

    static func parse(_ text: String, start: EventTime, line: String) throws(DomainError) -> Rule {
        var parts: [String: String] = [:]
        for piece in text.split(separator: ";", omittingEmptySubsequences: false) {
            let pair = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[1].isEmpty else { throw .malformedRecurrence(line: line) }
            let name = pair[0].uppercased()
            guard knownParts.contains(name) else { throw .unsupportedRecurrencePart(name) }
            guard parts.updateValue(pair[1].uppercased(), forKey: name) == nil else { throw .malformedRecurrence(line: line) }
        }
        guard let frequencyText = parts["FREQ"] else { throw .malformedRecurrence(line: line) }
        guard let frequency = frequencies.first(where: { $0.code == frequencyText })?.frequency else {
            throw .invalidRecurrenceValue(part: "FREQ", value: frequencyText)
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.minimumDaysInFirstWeek = 4
        calendar.firstWeekday = try parts["WKST"].map { value throws(DomainError) in try firstWeekday(value) } ?? mondayFirstWeekday

        var rule = Rule(calendar: calendar, frequency: frequency, interval: try interval(parts["INTERVAL"]), end: try end(parts, start: start))
        rule.matchingPolicy = .strict
        if let value = parts["BYMONTH"] { rule.months = try integers("BYMONTH", value, 1...12).map { Rule.Month($0) } }
        if let value = parts["BYWEEKNO"] { rule.weeks = try signedIntegers("BYWEEKNO", value, limit: 53) }
        if let value = parts["BYYEARDAY"] { rule.daysOfTheYear = try signedIntegers("BYYEARDAY", value, limit: 366) }
        if let value = parts["BYMONTHDAY"] { rule.daysOfTheMonth = try signedIntegers("BYMONTHDAY", value, limit: 31) }
        if let value = parts["BYDAY"] { rule.weekdays = try weekdayList(value) }
        if let value = parts["BYHOUR"] { rule.hours = try integers("BYHOUR", value, 0...23) }
        if let value = parts["BYMINUTE"] { rule.minutes = try integers("BYMINUTE", value, 0...59) }
        if let value = parts["BYSETPOS"] { rule.setPositions = try signedIntegers("BYSETPOS", value, limit: 366) }
        return rule
    }

    static func format(_ rule: Rule, start: EventTime) -> String {
        var parts = ["FREQ=\(code(of: rule.frequency))"]
        func add(_ name: String, _ values: [String]) {
            if !values.isEmpty { parts.append("\(name)=\(values.joined(separator: ","))") }
        }
        if rule.interval != 1 { parts.append("INTERVAL=\(rule.interval)") }
        if let count = rule.end.occurrences { parts.append("COUNT=\(count)") }
        if let until = rule.end.date { parts.append("UNTIL=\(untilText(until, start: start))") }
        add("BYMONTH", rule.months.map { String($0.index) })
        add("BYWEEKNO", rule.weeks.map(String.init))
        add("BYYEARDAY", rule.daysOfTheYear.map(String.init))
        add("BYMONTHDAY", rule.daysOfTheMonth.map(String.init))
        add("BYDAY", rule.weekdays.map(weekdayText))
        add("BYHOUR", rule.hours.map(String.init))
        add("BYMINUTE", rule.minutes.map(String.init))
        add("BYSETPOS", rule.setPositions.map(String.init))
        if rule.calendar.firstWeekday != mondayFirstWeekday {
            add("WKST", [weekdays[(rule.calendar.firstWeekday - 1) % weekdays.count].code])
        }
        return parts.joined(separator: ";")
    }

    private static func interval(_ value: String?) throws(DomainError) -> Int {
        guard let value else { return 1 }
        guard let number = Int(value), number >= 1 else { throw .invalidRecurrenceValue(part: "INTERVAL", value: value) }
        return number
    }

    private static func end(_ parts: [String: String], start: EventTime) throws(DomainError) -> Rule.End {
        switch (parts["COUNT"], parts["UNTIL"]) {
        case (.some, .some): throw .recurrenceHasCountAndUntil
        case (.some(let count), nil):
            guard let number = Int(count), number >= 1 else { throw .invalidRecurrenceValue(part: "COUNT", value: count) }
            return .afterOccurrences(number)
        case (nil, .some(let until)): return .afterDate(try untilDate(until, start: start))
        case (nil, nil): return .never
        }
    }

    private static func untilDate(_ value: String, start: EventTime) throws(DomainError) -> Date {
        let invalid = DomainError.invalidRecurrenceValue(part: "UNTIL", value: value)
        switch start {
        case .allDay:
            if let day = RecurrenceDateText.parseDay(value) { return WallClock.floating(of: day) }
            guard let instant = RecurrenceDateText.parseDateTime(value, floatingZone: .gmt) else { throw invalid }
            return WallClock.floating(of: WallClock.day(of: instant))
        case .timed(let range):
            if RecurrenceDateText.isDay(value) {
                guard let day = RecurrenceDateText.parseDay(value) else { throw invalid }
                return WallClock(zone: range.startZone).instant(of: day.adding(days: 1), hour: 0, minute: 0, second: 0) - 1
            }
            guard let instant = RecurrenceDateText.parseDateTime(value, floatingZone: range.startZone) else { throw invalid }
            return instant
        }
    }

    private static func untilText(_ until: Date, start: EventTime) -> String {
        switch start {
        case .allDay: RecurrenceDateText.format(WallClock.day(of: until))
        case .timed: RecurrenceDateText.formatUTC(until)
        }
    }

    private static func firstWeekday(_ value: String) throws(DomainError) -> Int {
        guard let index = weekdays.firstIndex(where: { $0.code == value }) else {
            throw .invalidRecurrenceValue(part: "WKST", value: value)
        }
        return index + 1
    }

    private static func integers(_ part: String, _ value: String, _ range: ClosedRange<Int>) throws(DomainError) -> [Int] {
        var numbers: [Int] = []
        for item in value.split(separator: ",", omittingEmptySubsequences: false) {
            guard let number = Int(item), range.contains(number) else { throw .invalidRecurrenceValue(part: part, value: value) }
            numbers.append(number)
        }
        return numbers
    }

    private static func signedIntegers(_ part: String, _ value: String, limit: Int) throws(DomainError) -> [Int] {
        let numbers = try integers(part, value, -limit...limit)
        guard !numbers.contains(0) else { throw .invalidRecurrenceValue(part: part, value: value) }
        return numbers
    }

    private static func weekdayList(_ value: String) throws(DomainError) -> [Rule.Weekday] {
        var list: [Rule.Weekday] = []
        for item in value.split(separator: ",", omittingEmptySubsequences: false) {
            let invalid = DomainError.invalidRecurrenceValue(part: "BYDAY", value: value)
            guard let day = weekdays.first(where: { item.hasSuffix($0.code) })?.weekday else { throw invalid }
            let ordinal = item.dropLast(2)
            if ordinal.isEmpty {
                list.append(.every(day))
            } else {
                guard let number = Int(ordinal), number != 0, (-53...53).contains(number) else { throw invalid }
                list.append(.nth(number, day))
            }
        }
        return list
    }

    private static func code(of frequency: Rule.Frequency) -> String {
        guard let entry = frequencies.first(where: { $0.frequency == frequency }) else {
            preconditionFailure("unsupported recurrence frequency")
        }
        return entry.code
    }

    private static func weekdayText(_ weekday: Rule.Weekday) -> String {
        func code(_ day: Locale.Weekday) -> String {
            guard let entry = weekdays.first(where: { $0.weekday == day }) else { preconditionFailure("unsupported weekday") }
            return entry.code
        }
        switch weekday {
        case .every(let day): return code(day)
        case .nth(let number, let day): return "\(number)\(code(day))"
        @unknown default: preconditionFailure("unsupported weekday rule")
        }
    }
}
