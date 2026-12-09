import Foundation

struct Clock: Hashable {
    static let evening = Clock(hour: 20, minute: 0)

    let hour: Int
    let minute: Int

    var minutesIntoDay: Int { hour * 60 + minute }

    private init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    init?(hour: Int, minute: Int, meridiem: String?) {
        guard (0...59).contains(minute) else { return nil }
        switch meridiem?.lowercased() {
        case "am"?:
            guard (1...12).contains(hour) else { return nil }
            self.init(hour: hour % 12, minute: minute)
        case "pm"?:
            guard (1...12).contains(hour) else { return nil }
            self.init(hour: hour % 12 + 12, minute: minute)
        default:
            guard (0...23).contains(hour) else { return nil }
            self.init(hour: hour, minute: minute)
        }
    }

    init?(_ match: TextScan.Match, suffix: String) {
        switch match.text("w" + suffix)?.lowercased() {
        case "noon"?: self.init(hour: 12, minute: 0)
        case "midnight"?: self.init(hour: 0, minute: 0)
        default:
            guard let hour = match.number("h" + suffix) else { return nil }
            self.init(
                hour: hour,
                minute: match.number("m" + suffix) ?? 0,
                meridiem: match.text("a" + suffix) ?? match.text("b" + suffix)
            )
        }
    }
}

struct MonthDay: Hashable {
    let month: Int
    let day: Int
}

enum DayRef: Hashable {
    case today
    case tonight
    case tomorrow
    case daysAhead(Int)
    case weekday(Locale.Weekday, strictlyAfter: Bool)
    case monthDay(MonthDay)
    case dayOfMonth(Int)
    case civil(CivilDate)
}

struct WhenFields {
    var day: DayRef?
    var start: Clock?
    var end: Clock?
    var afterNow: TimeInterval?
    var absolute: Date?
    var lastDay: MonthDay?
    var length: Duration?
    var allDay = false

    var isSinglePoint: Bool { end == nil && length == nil && lastDay == nil && !allDay }
}
