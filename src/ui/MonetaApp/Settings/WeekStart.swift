import Foundation

enum WeekStart: Int, CaseIterable {
    case monday = 2, tuesday, wednesday, thursday, friday, saturday
    case sunday = 1

    var week: [WeekStart] { (0..<7).map { WeekStart(rawValue: (rawValue - 1 + $0) % 7 + 1)! } }

    var isWorkday: Bool { !Calendar.current.isDateInWeekend(Calendar.current.nextDate(after: .now, matching: DateComponents(weekday: rawValue), matchingPolicy: .nextTime)!) }

    var name: String { Calendar.current.standaloneWeekdaySymbols[rawValue - 1] }

    var letter: String { Calendar.current.veryShortStandaloneWeekdaySymbols[rawValue - 1] }

    func number(of day: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = rawValue
        calendar.minimumDaysInFirstWeek = self == .monday ? 4 : 1
        return calendar.component(.weekOfYear, from: day)
    }
}
