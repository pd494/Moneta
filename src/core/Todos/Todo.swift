import DataDetection
import Foundation

public enum Priority: String, Codable, Sendable, CaseIterable {
    case low, medium, high
}

struct FoundDate: Sendable {
    let range: Range<String.Index>
    let start: Date
    let end: Date?
    let allDay: Bool
}

public enum Due: Codable, Hashable, Sendable {
    typealias Finder = @Sendable (_ text: String, _ zone: TimeZone, _ now: Date) async -> FoundDate?

    case day(DateComponents)
    case at(Date)

    private enum Key: String, CodingKey {
        case day, at
    }

    public func date(in zone: TimeZone) -> Date {
        switch self {
        case .day(let day): Calendar.gregorian(zone).date(from: day)!
        case .at(let date): date
        }
    }

    package func text(in zone: TimeZone) -> String {
        switch self {
        case .day(let day): day.text
        case .at(let date): date.formatted(in: zone)
        }
    }

    package init(parsing text: String, in zone: TimeZone, now: Date = .now) async throws {
        guard let found = await Self.first(in: text, zone: zone, now: now), found.range == text.startIndex..<text.endIndex else {
            throw HTTPError(400, "cannot read \"\(text)\" as a date")
        }
        self = found.due
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        guard let text = try container.decodeIfPresent(String.self, forKey: .day) else {
            self = .at(try container.decode(Date.self, forKey: .at))
            return
        }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else {
            throw DecodingError.dataCorruptedError(forKey: .day, in: container, debugDescription: text)
        }
        self = .day(DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .day(let day): try container.encode(day.text, forKey: .day)
        case .at(let date): try container.encode(date, forKey: .at)
        }
    }

    static func first(
        in text: String, zone: TimeZone, now: Date, find: Finder = detected
    ) async -> (range: Range<String.Index>, due: Due, minutes: Int?)? {
        let calendar = Calendar.gregorian(zone)
        if let match = text.firstMatch(of: /\bin ([1-9]\d{0,2}) (minutes?|mins?|hours?|hrs?)\b/.ignoresCase()) {
            let minutes = Int(match.1)! * (match.2.lowercased().hasPrefix("h") ? 60 : 1)
            let later = calendar.dateInterval(of: .minute, for: now.addingTimeInterval(TimeInterval(minutes * 60)))!.start
            return (match.range, .at(later), nil)
        }
        guard let detected = await find(text, zone, now) else {
            guard let match = text.firstMatch(of: /\bthis weekend\b|\bon the ([1-9]|[12]\d|3[01])(?:st|nd|rd|th)\b/.ignoresCase()) else { return nil }
            let target = match.1.map { DateComponents(day: Int($0)!) } ?? DateComponents(weekday: 7)
            let day = calendar.nextDate(after: calendar.startOfDay(for: now) - 1, matching: target, matchingPolicy: .strict)!
            return (match.range, .day(calendar.dateComponents([.year, .month, .day], from: day)), nil)
        }
        var range = detected.range
        var date = detected.start
        if let meal = text[range].prefixMatch(of: /(breakfast|brunch|lunch|dinner|supper)\s+/.ignoresCase()) {
            range = meal.range.upperBound..<range.upperBound
        }
        let timed = !detected.allDay
        let phrase = text[range]
        if date < (timed ? now : calendar.startOfDay(for: now)), !phrase.contains(/\d{4}/) {
            if phrase.contains(/jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|\d\/\d/.ignoresCase()) {
                date = calendar.date(byAdding: .year, value: 1, to: date)!
            } else if phrase.contains(/\d(?:st|nd|rd|th)\b/.ignoresCase()) {
                date = calendar.date(byAdding: .month, value: 1, to: date)!
            } else if timed, !phrase.replacing(/tonight|noon|midnight|am|pm|to|from|at/.ignoresCase(), with: "").contains(where: \.isLetter) {
                date = calendar.adding(days: 1, to: date)
            }
        }
        guard timed else {
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            guard let end = detected.end, end > detected.start else { return (range, .day(day), nil) }
            let days = calendar.days(from: detected.start, to: end) + 1
            return (range, .day(day), days * minutesPerDay)
        }
        guard let end = detected.end, end > detected.start else { return (range, .at(date), nil) }
        return (range, .at(date), Int(end.timeIntervalSince(detected.start) / 60))
    }

    @Sendable static func detected(in text: String, zone: TimeZone, now: Date) async -> FoundDate? {
        var options = DataDetector.Options()
        options.documentDate = now
        options.documentTimeZone = zone
        for await match in text.dataDetectorMatches(.calendarEvent, options: options) {
            guard let range = match.range, case .calendarEvent(let event) = match.details, let start = event.startDate else { continue }
            return FoundDate(range: range, start: start, end: event.endDate, allDay: event.allDay)
        }
        return nil
    }
}

public struct Repeat: Codable, Hashable, Sendable {
    package var kind = "schedule"
    public package(set) var rule: String

    public init(rule: String) {
        self.rule = rule
    }

    public var fields: [String: String] {
        Dictionary(rule.split(separator: ";").compactMap { part in
            let pair = part.split(separator: "=", maxSplits: 1)
            return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
        }) { $1 }
    }

    public init?(argument unit: String) {
        var text = "every \(unit)"
        guard let found = Self.take(from: &text), text.isEmpty else { return nil }
        self = found
    }

    public func next(after due: Due?, in zone: TimeZone, now: Date = .now, inclusive: Bool = false) throws -> Due {
        let calendar = Calendar.gregorian(zone)
        let fields = fields
        let anchor = due?.date(in: zone) ?? now
        let origin = calendar.dateComponents([.weekday, .day, .month, .year], from: anchor)
        let weekdays = fields["BYDAY"]?.components(separatedBy: ",")
        let monthDays = fields["BYMONTHDAY"]?.split(separator: ",").compactMap { Int($0) } ?? [origin.day!]
        let place = fields["BYSETPOS"].flatMap { Int($0) }
        let last = fields["UNTIL"].map { String($0.prefix(8)) }
        let interval = max(1, fields["INTERVAL"].flatMap { Int($0) } ?? 1)
        let today = calendar.startOfDay(for: now)
        let overdue = anchor < today
        let start = overdue ? today : calendar.startOfDay(for: max(anchor, now))
        let firstOffset = inclusive || overdue ? 0 : 1
        for offset in firstOffset...longestRepeatSearchDays {
            let day = calendar.adding(days: offset, to: start)
            let parts = calendar.dateComponents([.weekday, .day, .month, .year], from: day)
            let days = calendar.days(from: anchor, to: day)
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
                occurs = if let weekdays, let place {
                    calendar.isDay(day, at: place, among: weekdays)
                } else {
                    weekdays.map { $0.contains { calendar.isDay(day, $0) } } ?? monthDays.contains(parts.day!)
                }
                period = (parts.year! - origin.year!) * 12 + parts.month! - origin.month!
            case "YEARLY":
                occurs = parts.month == origin.month && parts.day == origin.day
                period = parts.year! - origin.year!
            default:
                continue
            }
            guard occurs, inclusive || period % interval == 0 else { continue }
            let next = occurrence(on: day, like: due, calendar: calendar)
            if overdue && next.date(in: zone) <= now { continue }
            if let last, String(format: "%04d%02d%02d", parts.year!, parts.month!, parts.day!) > last { break }
            return next
        }
        throw HTTPError(400, "the repeat rule \(rule) has no next day")
    }

    private func occurrence(on day: Date, like due: Due?, calendar: Calendar) -> Due {
        guard case .at(let time) = due else { return .day(calendar.dateComponents([.year, .month, .day], from: day)) }
        let clock = calendar.dateComponents([.hour, .minute], from: time)
        return .at(calendar.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day)!)
    }

    static func take(from text: inout String) -> Repeat? {
        if let match = text.take(/\bevery month on the ([1-9]|[12]\d|3[01])(?:st|nd|rd|th)\b(?! (?:mon|tue|wed|thu|fri|sat|sun))/.ignoresCase()) {
            return Repeat(rule: "FREQ=MONTHLY;BYMONTHDAY=\(match.1)")
        }
        if let match = text.take(/\bevery month on the (first|1st|second|2nd|third|3rd|fourth|4th|last) (mon|tue|wed|thu|fri|sat|sun)(?:day|sday|nesday|rsday|urday)?\b/.ignoresCase())
            ?? text.take(/\b(?:on )?(?:the )?(first|1st|second|2nd|third|3rd|fourth|4th|last) (mon|tue|wed|thu|fri|sat|sun)(?:day|sday|nesday|rsday|urday)? of (?:every|each) month\b/.ignoresCase()) {
            let place = switch match.1.lowercased() {
            case "first", "1st": "1"
            case "second", "2nd": "2"
            case "third", "3rd": "3"
            case "fourth", "4th": "4"
            default: "-1"
            }
            return Repeat(rule: "FREQ=MONTHLY;BYDAY=" + place + match.2.prefix(2).uppercased())
        }
        if let match = text.take(/\bevery (?:(other|[1-9]\d{0,2})(?: weeks? on)? )?((?:(?:weekday|(?:mon|tue|wed|thu|fri|sat|sun)(?:day|sday|nesday|rsday|urday)?)\b(?:,\s*and\s+|,\s*|\s+and\s+)?)+)/.ignoresCase()) {
            let words = match.2.lowercased().split { !$0.isLetter }.filter { $0 != "and" }
            let days = words.map { $0 == "weekday" ? "MO,TU,WE,TH,FR" : $0.prefix(2).uppercased() }
            return Repeat(rule: "FREQ=WEEKLY" + interval(match.1) + ";BYDAY=" + days.joined(separator: ","))
        }
        if let match = text.take(/\b(?:every (?:(other|[1-9]\d{0,2}) )?(day|week|month|year)s?|(daily|weekly|monthly|yearly)\s*$)/.ignoresCase()) {
            let unit = match.2.map { $0.lowercased() == "day" ? "daily" : $0 + "ly" }
            return Repeat(rule: "FREQ=" + (unit ?? String(match.3!)).uppercased() + interval(match.1))
        }
        return nil
    }

    private static func interval(_ every: Substring?) -> String {
        guard let every else { return "" }
        return ";INTERVAL=" + (every.lowercased() == "other" ? "2" : every)
    }
}

package struct IssueSource: Codable {
    package var url: String
    package var title: String
}

public struct CategoryLook: Codable, Equatable, Sendable {
    public var tone: String
    public var emoji: String?

    public init(tone: String, emoji: String? = nil) {
        self.tone = tone
        self.emoji = emoji
    }
}

public struct TodoList: Codable, Sendable {
    public package(set) var id: String
    public package(set) var name: String
    package var orderKey: String
    public package(set) var look: CategoryLook?

    static func take(from text: inout String, in lists: [TodoList]) -> TodoList? {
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
}

package enum TodoGroup: String, CaseIterable {
    case noDate = "No date"
    case today = "Today"
    case yesterday = "Yesterday"
    case earlier = "Earlier"
    case later = "Later"
    case completed = "Completed"
}

public struct Todo: Codable, Sendable, Identifiable {
    public package(set) var id: String
    public var title: String
    public var notes: String?
    public var listId: String
    package var orderKey: String
    public var due: Due?
    package var deadline: Due?
    public var estimateMinutes: Int?
    public var priority: Priority?
    public var `repeat`: Repeat?
    public package(set) var completedAt: Date?
    public var parentId: String?
    package var source: IssueSource?

    public static let inbox = "inbox"
    public static let reminders = "reminders"

    public func dueDate(in zone: TimeZone) -> Date? { due?.date(in: zone) }

    public init(id: String = newID(), title: String, listId: String = Todo.inbox) {
        self.id = id
        self.title = title
        self.listId = listId
        orderKey = ""
    }

    public mutating func move(to list: String) {
        if listId != list { parentId = nil }
        listId = list
    }

    public mutating func take(_ new: Todo, over old: Todo) {
        if new.title != old.title { title = new.title }
        if new.notes != old.notes { notes = new.notes }
        if new.listId != old.listId { move(to: new.listId) }
        if new.due != old.due { due = new.due }
        if new.estimateMinutes != old.estimateMinutes { estimateMinutes = new.estimateMinutes }
        if new.priority != old.priority { priority = new.priority }
        if new.repeat != old.repeat { `repeat` = new.repeat }
    }

    package func group(in zone: TimeZone, on now: Date = .now) -> TodoGroup {
        if completedAt != nil { return .completed }
        guard let due = due?.date(in: zone) else { return .noDate }
        let calendar = Calendar.gregorian(zone)
        if calendar.isDate(due, inSameDayAs: now) { return .today }
        if due > now { return .later }
        let yesterday = calendar.adding(days: -1, to: now)
        return calendar.isDate(due, inSameDayAs: yesterday) ? .yesterday : .earlier
    }

    package init(parsing text: String, lists: [TodoList], in zone: TimeZone, now: Date = .now) async throws {
        self = try await TodoSentence(text, lists: lists, in: zone, now: now).todo
    }

    func validate() throws {
        if title.allSatisfy(\.isWhitespace) { throw HTTPError(400, "a todo needs a title") }
        guard let minutes = estimateMinutes else { return }
        if !(1...maxEstimate).contains(minutes) { throw HTTPError(400, "an estimate is 1 minute to 24 hours") }
    }

    var onlyMirrorsIssue: Bool {
        title == source?.title && notes?.isEmpty != false && listId == Self.inbox && parentId == nil && completedAt == nil
            && due == nil && deadline == nil && estimateMinutes == nil && priority == nil && `repeat` == nil
    }

    public static func newID() -> String {
        String(UUID().uuidString.lowercased().replacing("-", with: "").prefix(12))
    }
}

struct Timing {
    private(set) var due: Due?
    private(set) var minutes: Int?
    let repeating: Repeat?
    private(set) var namesDay = false

    init(takenFrom text: inout String, in zone: TimeZone, now: Date, find: Due.Finder = Due.detected) async {
        var rest = text
        if let match = rest.take(/\bfor ([1-9]\d{0,3}) ?(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b/.ignoresCase()) {
            minutes = Int(match.1)! * (match.2.lowercased().hasPrefix("h") ? 60 : 1)
        }
        repeating = Repeat.take(from: &rest)
        var spelled: [(typed: String, full: String)] = []
        func spell(_ typed: Substring, _ full: String) -> String {
            spelled.append((String(typed), full))
            return full
        }
        rest = rest.replacing(/(\b[a-z]+ )?\b(1[0-2]|[1-9])-(1[0-2]|[1-9])\b(?![\/\d])/.ignoresCase()) {
            $0.1?.contains(/^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)/.ignoresCase()) == true ? String($0.0)
                : spell($0.0, "\($0.1 ?? "")from \($0.2) to \($0.3)")
        }
        rest = rest.replacing(/(?:\bat )?\b(noon|midnight)\b/.ignoresCase()) { spell($0.0, "at \($0.1)") }
        rest = rest.replacing(/\bat (1[0-2]|[1-9])(:[0-5]\d)?(?![\w:]|\s*[ap]m\b)/.ignoresCase()) {
            spell($0.0, "at \($0.1)\($0.2 ?? "")" + (7..<12 ~= Int($0.1)! ? "am" : "pm"))
        }
        if let found = await Due.first(in: rest, zone: zone, now: now, find: find) {
            let phrase = rest[found.range]
            due = found.due
            namesDay = phrase.contains(/\d\/\d|\d{4}|tonight/.ignoresCase())
                || phrase.replacing(/noon|midnight|am|pm|to|from|at/.ignoresCase(), with: "").contains(where: \.isLetter)
            minutes = minutes ?? found.minutes
            rest.remove(found.range)
        }
        for word in spelled.reversed() { rest = rest.replacing(word.full, with: word.typed) }
        text = rest.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: .init(charactersIn: " ,.:;-"))
    }

    var isEmpty: Bool { due == nil && minutes == nil && repeating == nil }
}

let maxEstimate = 1440

private let longestRepeatSearchDays = 2922
let minutesPerDay = 1440

extension Calendar {
    fileprivate func isDay(_ date: Date, at place: Int, among weekdays: [String]) -> Bool {
        let named = { (date: Date) in weekdays.contains(weekdayCodes[component(.weekday, from: date) - 1]) }
        guard named(date), let month = dateInterval(of: .month, for: date), let count = range(of: .day, in: .month, for: date)?.count else { return false }
        let days = (0..<count).map { adding(days: $0, to: month.start) }.filter(named)
        let index = place > 0 ? place - 1 : days.count + place
        return days.indices.contains(index) && isDate(days[index], inSameDayAs: date)
    }

    fileprivate func isDay(_ date: Date, _ entry: String) -> Bool {
        guard entry.suffix(2) == weekdayCodes[component(.weekday, from: date) - 1], let place = Int(entry.dropLast(2)) else { return false }
        let day = component(.day, from: date), days = range(of: .day, in: .month, for: date)!.count
        return place > 0 ? (day - 1) / 7 + 1 == place : (days - day) / 7 + 1 == -place
    }
}

extension String {
    mutating func take<Output>(_ regex: Regex<Output>) -> Regex<Output>.Match? {
        guard let match = firstMatch(of: regex) else { return nil }
        remove(match.range)
        return match
    }

    fileprivate mutating func remove(_ range: Range<String.Index>) {
        var start = range.lowerBound
        if let joining = self[..<start].firstMatch(of: /(?:\b(?:on|at|for|with|by|from|before|until)\s+)+$/.ignoresCase()) {
            start = joining.range.lowerBound
        }
        removeSubrange(start..<range.upperBound)
    }
}
