import Foundation

package enum Priority: String, Codable {
    case low, medium, high
}

package enum Due: Codable {
    case day(Date)
    case at(Date)

    private enum Key: String, CodingKey {
        case day, at
    }

    private static var dayStyle: Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
    }

    package var date: Date {
        switch self {
        case .day(let date), .at(let date): date
        }
    }

    package var text: String {
        switch self {
        case .day(let date): date.formatted(Self.dayStyle)
        case .at(let date): date.formatted(in: .current)
        }
    }

    package init?(argument text: String) {
        guard let found = firstDate(in: text), found.range == text.startIndex..<text.endIndex else { return nil }
        self = found.due
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        if let day = try container.decodeIfPresent(String.self, forKey: .day) {
            self = .day(try Date(day, strategy: Self.dayStyle))
        } else {
            self = .at(try container.decode(Date.self, forKey: .at))
        }
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .day(let date): try container.encode(date.formatted(Self.dayStyle), forKey: .day)
        case .at(let date): try container.encode(date, forKey: .at)
        }
    }
}

package struct Repeat: Codable {
    package var kind = "schedule"
    package var rule: String

    package init(rule: String) {
        self.rule = rule
    }

    package init?(argument unit: String) {
        var text = "every \(unit)"
        guard let found = takeRepeat(from: &text), text.isEmpty else { return nil }
        self = found
    }

    package func next(after due: Due?, now: Date = .now, calendar: Calendar = .gregorian(NSTimeZone.default), inclusive: Bool = false) throws -> Due {
        var fields: [String: String] = [:]
        for part in rule.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { fields[String(pair[0])] = String(pair[1]) }
        }
        let anchor = due?.date ?? now
        let anchorDay = calendar.startOfDay(for: anchor)
        let origin = calendar.dateComponents([.weekday, .day, .month, .year], from: anchor)
        let weekdays = fields["BYDAY"]?.components(separatedBy: ",")
        let monthDay = fields["BYMONTHDAY"].flatMap { Int($0) } ?? origin.day
        let interval = max(1, fields["INTERVAL"].flatMap { Int($0) } ?? 1)
        let start = calendar.startOfDay(for: max(anchor, now))
        for offset in (inclusive ? 0 : 1)...2922 {
            let day = calendar.adding(days: offset, to: start)
            let parts = calendar.dateComponents([.weekday, .day, .month, .year], from: day)
            let days = calendar.dateComponents([.day], from: anchorDay, to: day).day!
            let occurs: Bool
            let period: Int
            switch fields["FREQ"] {
            case "DAILY":
                occurs = true
                period = days
            case "WEEKLY":
                occurs = weekdays.map { $0.contains(weekdayCodes[parts.weekday! - 1]) } ?? (parts.weekday == origin.weekday)
                period = (days + (origin.weekday! + 5) % 7) / 7
            case "MONTHLY":
                occurs = parts.day == monthDay
                period = (parts.year! - origin.year!) * 12 + parts.month! - origin.month!
            case "YEARLY":
                occurs = parts.month == origin.month && parts.day == origin.day
                period = parts.year! - origin.year!
            default:
                occurs = false
                period = 0
            }
            guard occurs, period % interval == 0 else { continue }
            guard case .at(let time) = due else { return .day(day) }
            let clock = calendar.dateComponents([.hour, .minute], from: time)
            return .at(calendar.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day)!)
        }
        throw HTTPError(400, "the repeat rule \(rule) has no next day")
    }
}

package struct IssueSource: Codable {
    package var provider: String
    package var ref: String
    package var url: String
    package var title: String
    package var state: String
}

package struct TodoList: Codable {
    package var id: String
    package var name: String
    package var orderKey: String
}

package enum TodoGroup: String, CaseIterable {
    case noDate = "No date"
    case today = "Today"
    case yesterday = "Yesterday"
    case earlier = "Earlier"
    case later = "Later"
    case completed = "Completed"
}

package struct Todo: Codable {
    package var id: String
    package var title: String
    package var notes: String?
    package var listId: String
    package var orderKey: String
    package var due: Due?
    package var deadline: Due?
    package var estimateMinutes: Int?
    package var priority: Priority?
    package var `repeat`: Repeat?
    package var completedAt: Date?
    package var parentId: String?
    package var source: IssueSource?

    package init(title: String, listId: String = "inbox") {
        id = newID()
        self.title = title
        self.listId = listId
        orderKey = ""
    }

    package func group(on now: Date = .now) -> TodoGroup {
        if completedAt != nil { return .completed }
        guard let due else { return .noDate }
        let calendar = Calendar.current
        if calendar.isDate(due.date, inSameDayAs: now) { return .today }
        if due.date > now { return .later }
        let yesterday = calendar.adding(days: -1, to: now)
        return calendar.isDate(due.date, inSameDayAs: yesterday) ? .yesterday : .earlier
    }

    package init(parsing text: String, lists: [TodoList], now: Date = .now) throws {
        var rest = text
        var estimate: Int?
        if let match = rest.take(/\bfor ([1-9]\d{0,3}) ?(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b/.ignoresCase()) {
            let minutes = Int(match.1)! * (match.2.lowercased().hasPrefix("h") ? 60 : 1)
            if minutes > maxEstimate { throw HTTPError(400, "an estimate is at most 24 hours") }
            estimate = minutes
        }
        let repeating = takeRepeat(from: &rest)
        let list = takeList(from: &rest, in: lists)
        let priority = rest.take(/(?:^|\s)!(low|medium|high)(?=\s|$)/.ignoresCase()).flatMap { Priority(rawValue: $0.1.lowercased()) }
        rest = rest.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var due: Due?
        if let found = firstDate(in: rest, now: now) {
            var before = rest[..<found.range.lowerBound].split(whereSeparator: \.isWhitespace)
            if let last = before.last, ["at", "on", "by", "before", "until", "from"].contains(last.lowercased()) { before.removeLast() }
            let after = rest[found.range.upperBound...].split(whereSeparator: \.isWhitespace)
            if !before.isEmpty || !after.isEmpty {
                rest = (before + after).joined(separator: " ")
                due = found.due
                estimate = estimate ?? found.minutes
            }
        }
        if rest.isEmpty { throw HTTPError(400, "the text has no title") }
        if let repeating { due = try repeating.next(after: due, now: now, inclusive: true) }
        self.init(title: rest, listId: list?.id ?? "inbox")
        self.due = due
        self.estimateMinutes = estimate
        self.priority = priority
        self.repeat = repeating
    }
}

func newID() -> String {
    String(UUID().uuidString.lowercased().replacing("-", with: "").prefix(12))
}

private let maxEstimate = 1440

private let weekdayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

private func takeRepeat(from text: inout String) -> Repeat? {
    if let match = text.take(/\bevery month on the ([1-9]|[12]\d|3[01])(?:st|nd|rd|th)\b/.ignoresCase()) {
        return Repeat(rule: "FREQ=MONTHLY;BYMONTHDAY=\(match.1)")
    }
    if let match = text.take(/\bevery (weekday|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b/.ignoresCase()) {
        let days = match.1.lowercased() == "weekday" ? "MO,TU,WE,TH,FR" : match.1.prefix(2).uppercased()
        return Repeat(rule: "FREQ=WEEKLY;BYDAY=\(days)")
    }
    if let match = text.take(/\b(?:every (?:(other|[1-9]\d{0,2}) )?(day|week|month|year)s?|(daily|weekly|monthly|yearly))\b/.ignoresCase()) {
        let frequencies = [
            "day": "DAILY", "daily": "DAILY", "week": "WEEKLY", "weekly": "WEEKLY", "month": "MONTHLY", "monthly": "MONTHLY",
            "year": "YEARLY", "yearly": "YEARLY",
        ]
        var rule = "FREQ=\(frequencies[(match.2 ?? match.3)!.lowercased()]!)"
        if let every = match.1 { rule += ";INTERVAL=\(every.lowercased() == "other" ? "2" : every)" }
        return Repeat(rule: rule)
    }
    return nil
}

private func takeList(from text: inout String, in lists: [TodoList]) -> TodoList? {
    let longestFirst = lists.sorted { $0.name.count > $1.name.count }
    for at in text.indices where text[at] == "@" && (at == text.startIndex || text[text.index(before: at)].isWhitespace) {
        let name = text.index(after: at)
        for list in longestFirst {
            if let match = text.range(of: list.name, options: [.caseInsensitive, .anchored], range: name..<text.endIndex),
                match.upperBound == text.endIndex || text[match.upperBound].isWhitespace
            {
                text.removeSubrange(at..<match.upperBound)
                return list
            }
        }
    }
    return nil
}

private func firstDate(in text: String, now: Date = .now) -> (range: Range<String.Index>, due: Due, minutes: Int?)? {
    let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    guard let match = detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        var date = match.date, var range = Range(match.range, in: text)
    else { return nil }
    if let meal = text[range].prefixMatch(of: /(breakfast|brunch|lunch|dinner|supper)\s+/.ignoresCase()) {
        range = meal.range.upperBound..<range.upperBound
    }
    let timed = match.value(forKey: "timeIsSignificant") as? Bool == true
    let words = text[range].replacing(/am|pm|to|from|at/.ignoresCase(), with: "")
    if timed, date < now, !words.contains(where: \.isLetter) {
        date = Calendar.current.adding(days: 1, to: date)
    }
    guard timed else { return (range, .day(Calendar.current.startOfDay(for: date)), nil) }
    return (range, .at(date), match.duration > 0 && match.duration <= Double(maxEstimate * 60) ? Int(match.duration / 60) : nil)
}

extension String {
    fileprivate mutating func take<Output>(_ regex: Regex<Output>) -> Regex<Output>.Match? {
        guard let match = firstMatch(of: regex) else { return nil }
        removeSubrange(match.range)
        return match
    }
}
