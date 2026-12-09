import Foundation

enum WhenGrammar {
    static func scan(_ scan: inout TextScan) -> WhenFields {
        var fields = WhenFields()
        if let relative = scan.take(relative, as: .date, parse: relativeOffset) {
            switch relative {
            case .seconds(let seconds): fields.afterNow = seconds
            case .days(let days): fields.day = .daysAhead(days)
            }
        }
        if scan.take(allDay, as: .allDay, parse: { _ in true }) != nil { fields.allDay = true }
        if fields.day == nil, fields.afterNow == nil { scanDay(&scan, into: &fields) }
        if fields.start == nil, fields.absolute == nil, fields.afterNow == nil {
            if let range = scan.take(timeRange, as: .time, parse: clockRange) {
                fields.start = range.start
                fields.end = range.end
            } else {
                fields.start = scan.take(timeOfDay, as: .time) { Clock($0, suffix: "") }
            }
        }
        fields.length = scan.take(length, as: .length, parse: lengthValue)
        return fields
    }

    private static func scanDay(_ scan: inout TextScan, into fields: inout WhenFields) {
        if let stamp = scan.take(isoDate, as: .date, parse: isoStamp) {
            fields.day = .civil(stamp.day)
            fields.start = stamp.clock
            fields.absolute = stamp.absolute
        } else if let range = scan.take(monthRange, as: .date, parse: monthDayRange) {
            fields.day = .monthDay(range.first)
            fields.lastDay = range.last
        } else {
            fields.day = scan.take(slashDate, as: .date, parse: slashDay)
                ?? scan.take(monthDay, as: .date, parse: monthFirstDay)
                ?? scan.take(dayMonth, as: .date, parse: dayFirstDay)
                ?? scan.take(ordinal, as: .date) { $0.number("d").map(DayRef.dayOfMonth) }
                ?? scan.take(dayWord, as: .date, parse: dayWordValue)
                ?? scan.take(weekday, as: .date, parse: weekdayValue)
        }
    }

    private enum Relative {
        case seconds(TimeInterval)
        case days(Int)
    }

    private struct IsoStamp {
        let day: CivilDate
        let clock: Clock?
        let absolute: Date?
    }

    private static let close = #"(?![\p{L}\p{N}_@/'])"#
    private static let weekdayNames = #"mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?"#
    private static let monthNames = #"jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"#
    private static let ordinalSuffix = #"(?:st|nd|rd|th)"#
    private static let rangeJoin = #"(?:\s*[-–—]\s*|\s+(?:to|until|till)\s+)"#

    private static func clockText(_ suffix: String) -> String {
        #"(?:(?<h\#(suffix)>\d{1,2})(?:(?::(?<m\#(suffix)>\d{2})\s*(?<a\#(suffix)>[ap]m)?)|\s*(?<b\#(suffix)>[ap]m))|(?<w\#(suffix)>noon|midnight))"#
    }

    private static let relative = Pattern(#"in\s+(?<n>\d+|an?|one)\s+(?<u>minutes?|mins?|hours?|hrs?|days?|weeks?)\#(close)"#)
    private static let allDay = Pattern(#"all[- ]?day\#(close)"#)
    private static let isoDate = Pattern(
        #"(?<y>\d{4})-(?<mo>\d{2})-(?<d>\d{2})(?:[T ](?<h>\d{2}):(?<mi>\d{2})(?::(?<s>\d{2}))?(?<z>Z|[+-]\d{2}(?::?\d{2})?)?)?\#(close)"#
    )
    private static let slashDate = Pattern(#"(?<mo>\d{1,2})/(?<d>\d{1,2})(?:/(?<y>\d{4}|\d{2}))?\#(close)"#)
    private static let monthRange = Pattern(
        #"(?:(?:on|from|by)\s+)?(?<mo1>\#(monthNames))\s+(?<d1>\d{1,2})\#(ordinalSuffix)?\#(rangeJoin)(?:(?<mo2>\#(monthNames))\s+)?(?<d2>\d{1,2})\#(ordinalSuffix)?\#(close)"#
    )
    private static let monthDay = Pattern(
        #"(?:(?:on|by)\s+)?(?<mo>\#(monthNames))\s+(?<d>\d{1,2})\#(ordinalSuffix)?(?:,?\s+(?<y>\d{4}))?\#(close)"#
    )
    private static let dayMonth = Pattern(
        #"(?:(?:on|by)\s+)?(?<d>\d{1,2})\#(ordinalSuffix)?\s+(?:of\s+)?(?<mo>\#(monthNames))\#(close)"#
    )
    private static let ordinal = Pattern(#"(?:(?:on|by|the)\s+)?(?<d>\d{1,2})\#(ordinalSuffix)\#(close)"#)
    private static let dayWord = Pattern(#"(?:(?:on|by)\s+)?(?<w>today|tomorrow|tmrw|tmr|tonight)\#(close)"#)
    private static let weekday = Pattern(#"(?:(?:on|by)\s+)?(?:(?<mod>next|this)\s+)?(?<w>\#(weekdayNames))\#(close)"#)
    private static let timeRange = Pattern(
        #"(?:(?:from|at)\s+)?(?:(?<h1>\d{1,2})(?::(?<m1>\d{2}))?\s*(?<a1>[ap]m)?|(?<w1>noon|midnight))\#(rangeJoin)\#(clockText("2"))\#(close)"#
    )
    private static let timeOfDay = Pattern(#"(?:at\s+)?\#(clockText(""))\#(close)"#)
    private static let length = Pattern(
        #"(?:for\s+)?(?:(?<h>\d+(?:\.\d+)?)\s*(?:hours?|hrs?|h)(?!\p{L})(?:\s*(?<m>\d+)\s*(?:minutes?|mins?|m)(?![\p{L}\p{N}]))?|(?<m2>\d+)\s*(?:minutes?|mins?|m)(?![\p{L}\p{N}]))\#(close)"#
    )

    private static func relativeOffset(_ match: TextScan.Match) -> Relative? {
        guard let count = match.number("n") ?? (match.text("n") == nil ? nil : 1),
              let unit = match.text("u")?.lowercased().first else { return nil }
        switch unit {
        case "m": return .seconds(Double(count) * 60)
        case "h": return .seconds(Double(count) * 3600)
        case "d": return .days(count)
        default: return .days(count * 7)
        }
    }

    private static func isoStamp(_ match: TextScan.Match) -> IsoStamp? {
        guard let year = match.number("y"), let month = match.number("mo"), let dayNumber = match.number("d"),
              let day = CivilDate(year: year, month: month, day: dayNumber) else { return nil }
        guard let hour = match.number("h"), let minute = match.number("mi") else {
            return IsoStamp(day: day, clock: nil, absolute: nil)
        }
        let second = match.number("s") ?? 0
        guard let clock = Clock(hour: hour, minute: minute, meridiem: nil), second < 60 else { return nil }
        guard let designator = match.text("z") else { return IsoStamp(day: day, clock: clock, absolute: nil) }
        guard let offset = utcOffset(designator) else { return nil }
        let wallTime = WallClock.utc.instant(of: day, hour: hour, minute: minute, second: second)
        return IsoStamp(day: day, clock: clock, absolute: wallTime - offset)
    }

    private static func utcOffset(_ designator: String) -> TimeInterval? {
        guard designator.uppercased() != "Z" else { return 0 }
        let digits = designator.dropFirst().filter(\.isNumber)
        guard let hours = Int(digits.prefix(2)), let minutes = digits.count > 2 ? Int(digits.dropFirst(2)) : 0,
              hours < 24, minutes < 60 else { return nil }
        let magnitude = TimeInterval(hours * 3600 + minutes * 60)
        return designator.hasPrefix("-") ? -magnitude : magnitude
    }

    private static func slashDay(_ match: TextScan.Match) -> DayRef? {
        guard let month = match.number("mo"), let day = match.number("d") else { return nil }
        guard let year = match.number("y") else { return monthDayRef(month: month, day: day) }
        return CivilDate(year: year < 100 ? 2000 + year : year, month: month, day: day).map(DayRef.civil)
    }

    private static func monthFirstDay(_ match: TextScan.Match) -> DayRef? {
        guard let month = match.text("mo").flatMap(monthNumber), let day = match.number("d") else { return nil }
        guard let year = match.number("y") else { return monthDayRef(month: month, day: day) }
        return CivilDate(year: year, month: month, day: day).map(DayRef.civil)
    }

    private static func dayFirstDay(_ match: TextScan.Match) -> DayRef? {
        guard let month = match.text("mo").flatMap(monthNumber), let day = match.number("d") else { return nil }
        return monthDayRef(month: month, day: day)
    }

    private static func monthDayRef(month: Int, day: Int) -> DayRef? {
        CivilDate(year: 2024, month: month, day: day) == nil ? nil : .monthDay(MonthDay(month: month, day: day))
    }

    private static func monthDayRange(_ match: TextScan.Match) -> (first: MonthDay, last: MonthDay)? {
        guard let firstMonth = match.text("mo1").flatMap(monthNumber), let firstDay = match.number("d1"),
              let lastDay = match.number("d2"),
              CivilDate(year: 2024, month: firstMonth, day: firstDay) != nil else { return nil }
        let lastMonth = match.text("mo2").flatMap(monthNumber) ?? firstMonth
        guard CivilDate(year: 2024, month: lastMonth, day: lastDay) != nil,
              lastMonth != firstMonth || lastDay > firstDay else { return nil }
        return (MonthDay(month: firstMonth, day: firstDay), MonthDay(month: lastMonth, day: lastDay))
    }

    private static func dayWordValue(_ match: TextScan.Match) -> DayRef? {
        switch match.text("w")?.lowercased() {
        case "today"?: .today
        case "tonight"?: .tonight
        case "tomorrow"?, "tmrw"?, "tmr"?: .tomorrow
        default: nil
        }
    }

    private static func weekdayValue(_ match: TextScan.Match) -> DayRef? {
        guard let weekday = match.text("w").flatMap(weekdayNamed) else { return nil }
        return .weekday(weekday, strictlyAfter: match.text("mod")?.lowercased() == "next")
    }

    private static func clockRange(_ match: TextScan.Match) -> (start: Clock, end: Clock)? {
        guard let end = Clock(match, suffix: "2") else { return nil }
        if match.text("w1") != nil || match.text("a1") != nil {
            return Clock(match, suffix: "1").map { ($0, end) }
        }
        guard let hour = match.number("h1") else { return nil }
        let minute = match.number("m1") ?? 0
        guard let endMeridiem = match.text("a2") ?? match.text("b2") else {
            return Clock(hour: hour, minute: minute, meridiem: nil).map { ($0, end) }
        }
        let flipped = endMeridiem.lowercased() == "pm" ? "am" : "pm"
        for meridiem in [endMeridiem, flipped] {
            if let start = Clock(hour: hour, minute: minute, meridiem: meridiem), start.minutesIntoDay <= end.minutesIntoDay {
                return (start, end)
            }
        }
        return nil
    }

    private static func lengthValue(_ match: TextScan.Match) -> Duration? {
        let hours = match.text("h").flatMap { Double($0) } ?? 0
        let minutes = Double(match.number("m") ?? match.number("m2") ?? 0)
        let seconds = hours * 3600 + minutes * 60
        return seconds > 0 ? .seconds(seconds) : nil
    }

    static func weekdayNamed(_ name: String) -> Locale.Weekday? {
        let weekdays: [String: Locale.Weekday] = [
            "mon": .monday, "tue": .tuesday, "wed": .wednesday, "thu": .thursday,
            "fri": .friday, "sat": .saturday, "sun": .sunday,
        ]
        return weekdays[String(name.lowercased().prefix(3))]
    }

    private static func monthNumber(_ name: String) -> Int? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return months.firstIndex(of: String(name.lowercased().prefix(3))).map { $0 + 1 }
    }
}
