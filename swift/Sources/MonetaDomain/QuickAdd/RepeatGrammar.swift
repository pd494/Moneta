import Foundation

struct RepeatRule {
    let rule: Calendar.RecurrenceRule
    let weekdays: Set<Locale.Weekday>?
}

enum RepeatGrammar {
    private static let weekdayNames = #"mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?"#
    private static let listJoin = #"(?:\s*,\s*(?:and\s+)?|\s+and\s+|\s*&\s*)"#
    private static let close = #"(?![\p{L}\p{N}_@/'])"#

    private static let weekdaysOnly = Pattern(#"(?:every\s+weekdays?|weekdays)\#(close)"#)
    private static let interval = Pattern(
        #"every\s+(?:(?<n>\d+)\s+|(?<other>other)\s+)?(?<unit>day|week|month|year)s?\#(close)"#
    )
    private static let namedDays = Pattern(
        #"every\s+(?<days>(?:\#(weekdayNames))(?:\#(listJoin)(?:\#(weekdayNames)))*)\#(close)"#
    )
    private static let adverb = Pattern(#"(?<word>daily|weekly|monthly|yearly|annually)\#(close)"#)
    private static let dayName = Pattern(#"(?:\#(weekdayNames))(?![\p{L}])"#)

    static func scan(_ scan: inout TextScan) -> RepeatRule? {
        if scan.take(weekdaysOnly, as: .repeats, parse: { _ in true }) != nil {
            return make(.weekly, weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday])
        }
        if let rule = scan.take(interval, as: .repeats, parse: intervalRule) { return rule }
        if let rule = scan.take(namedDays, as: .repeats, parse: namedDaysRule) { return rule }
        return scan.take(adverb, as: .repeats, parse: adverbRule)
    }

    private static func intervalRule(_ match: TextScan.Match) -> RepeatRule? {
        guard let frequency = frequency(match.text("unit")) else { return nil }
        let count = match.text("other") != nil ? 2 : match.number("n") ?? 1
        return count >= 1 ? make(frequency, interval: count) : nil
    }

    private static func namedDaysRule(_ match: TextScan.Match) -> RepeatRule? {
        guard let list = match.text("days") else { return nil }
        let weekdays = list.matches(of: dayName.regex).compactMap { WhenGrammar.weekdayNamed(String(list[$0.range])) }
        return weekdays.isEmpty ? nil : make(.weekly, weekdays: Set(weekdays))
    }

    private static func adverbRule(_ match: TextScan.Match) -> RepeatRule? {
        switch match.text("word")?.lowercased() {
        case "daily"?: make(.daily)
        case "weekly"?: make(.weekly)
        case "monthly"?: make(.monthly)
        case "yearly"?, "annually"?: make(.yearly)
        default: nil
        }
    }

    private static func frequency(_ unit: String?) -> Calendar.RecurrenceRule.Frequency? {
        switch unit?.lowercased() {
        case "day"?: .daily
        case "week"?: .weekly
        case "month"?: .monthly
        case "year"?: .yearly
        default: nil
        }
    }

    private static func make(
        _ frequency: Calendar.RecurrenceRule.Frequency,
        interval: Int = 1,
        weekdays: Set<Locale.Weekday>? = nil
    ) -> RepeatRule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.minimumDaysInFirstWeek = 4
        calendar.firstWeekday = 2
        var rule = Calendar.RecurrenceRule(calendar: calendar, frequency: frequency, interval: interval, end: .never)
        rule.matchingPolicy = .strict
        rule.weekdays = Locale.Weekday.mondayFirst.filter { weekdays?.contains($0) == true }.map { .every($0) }
        return RepeatRule(rule: rule, weekdays: weekdays)
    }
}

extension Locale.Weekday {
    static let sundayFirst: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
    static let mondayFirst: [Locale.Weekday] = Array(sundayFirst.dropFirst()) + [.sunday]
}
