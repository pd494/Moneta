import EventKit
import Moneta

private let units: [(name: String, frequency: EKRecurrenceFrequency)] = [("DAILY", .daily), ("WEEKLY", .weekly), ("MONTHLY", .monthly), ("YEARLY", .yearly)]
private let until = Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted)

extension EKRecurrenceRule {
    var rule: String {
        var parts = ["FREQ=" + (units.first { $0.frequency == frequency }?.name ?? "DAILY")]
        func add(_ key: String, _ numbers: [NSNumber]?) {
            if let numbers, !numbers.isEmpty { parts.append("\(key)=" + numbers.map(\.stringValue).joined(separator: ",")) }
        }
        if interval > 1 {
            parts.append("INTERVAL=\(interval)")
            if frequency == .weekly, firstDayOfTheWeek > 0 { parts.append("WKST=" + weekdayCodes[firstDayOfTheWeek - 1]) }
        }
        if let days = daysOfTheWeek, !days.isEmpty {
            parts.append("BYDAY=" + days.map { ($0.weekNumber == 0 ? "" : "\($0.weekNumber)") + weekdayCodes[$0.dayOfTheWeek.rawValue - 1] }.joined(separator: ","))
        }
        add("BYMONTHDAY", daysOfTheMonth)
        add("BYMONTH", monthsOfTheYear)
        add("BYWEEKNO", weeksOfTheYear)
        add("BYYEARDAY", daysOfTheYear)
        add("BYSETPOS", setPositions)
        if let count = recurrenceEnd?.occurrenceCount, count > 0 { parts.append("COUNT=\(count)") }
        if let end = recurrenceEnd?.endDate { parts.append("UNTIL=" + end.formatted(until)) }
        return parts.joined(separator: ";")
    }

    private static func end(_ text: String) -> Date? {
        if text.count > 8 { return try? until.parseStrategy.parse(text) }
        return (try? Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.omitted).parseStrategy.parse(text)).map { $0 + 86_399 }
    }

    convenience init?(_ repeats: Repeat) {
        let fields = repeats.fields
        guard let unit = units.first(where: { $0.name == fields["FREQ"] }) else { return nil }
        let numbers = { (key: String) in fields[key]?.split(separator: ",").compactMap { Int($0) }.map { NSNumber(value: $0) } }
        let days = fields["BYDAY"]?.split(separator: ",").compactMap { day in
            weekdayCodes.firstIndex(of: String(day.suffix(2))).flatMap { EKWeekday(rawValue: $0 + 1) }.map { EKRecurrenceDayOfWeek($0, weekNumber: Int(day.dropLast(2)) ?? 0) }
        }
        let count = fields["COUNT"].flatMap { Int($0) }.map { EKRecurrenceEnd(occurrenceCount: max($0, 1)) }
        let last = fields["UNTIL"].flatMap(Self.end).map { EKRecurrenceEnd(end: $0) }
        self.init(recurrenceWith: unit.frequency, interval: max(fields["INTERVAL"].flatMap { Int($0) } ?? 1, 1), daysOfTheWeek: days, daysOfTheMonth: numbers("BYMONTHDAY"),
                  monthsOfTheYear: numbers("BYMONTH"), weeksOfTheYear: numbers("BYWEEKNO"), daysOfTheYear: numbers("BYYEARDAY"), setPositions: numbers("BYSETPOS"), end: count ?? last)
    }
}
