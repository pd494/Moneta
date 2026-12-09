import Foundation
import MonetaDomain
import Testing

enum Zones {
    static let newYork = zone("America/New_York")
    static let zurich = zone("Europe/Zurich")

    static func zone(_ identifier: String) -> TimeZone {
        guard let zone = TimeZone(identifier: identifier) else { preconditionFailure("unknown zone \(identifier)") }
        return zone
    }
}

func localDate(_ text: String, in zone: TimeZone) -> Date {
    let parts = text.split { $0 == "-" || $0 == " " || $0 == ":" }.compactMap { Int($0) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let components = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 4 ? parts[4] : 0)
    guard let date = calendar.date(from: components) else { preconditionFailure("bad date \(text)") }
    return date
}

func localText(_ date: Date, in zone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    return String(format: "%04d-%02d-%02d %02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
}

func timedTime(_ start: String, hours: Double = 1, in zone: TimeZone) throws -> EventTime {
    let begin = localDate(start, in: zone)
    return .timed(try TimedRange(start: begin, end: begin + hours * 3600, zone: zone))
}

func allDayTime(_ first: String, days: Int = 1) throws -> EventTime {
    let day = try #require(CivilDate(first))
    return .allDay(try DayRange(first: day, endExclusive: day.adding(days: days)))
}

func series(_ rule: String, first: EventTime, zone: TimeZone, extra: [String] = []) throws -> RecurringSeries {
    let recurrence = try RFC5545.parse(["RRULE:\(rule)"] + extra, start: first)
    return RecurringSeries(id: EventID.generate(), first: first, recurrence: recurrence, zone: zone)
}

func window(_ from: String, _ to: String, in zone: TimeZone) -> DateInterval {
    DateInterval(start: localDate(from, in: zone), end: localDate(to, in: zone))
}

func startTexts(_ occurrences: [SeriesOccurrence], in zone: TimeZone) -> [String] {
    occurrences.map { occurrence in
        switch occurrence.time {
        case .timed(let range): localText(range.start, in: zone)
        case .allDay(let range): range.first.description
        }
    }
}
