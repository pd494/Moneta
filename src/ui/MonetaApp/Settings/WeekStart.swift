import Foundation

enum WeekStart: Int, CaseIterable {
    case monday = 2, tuesday, wednesday, thursday, friday, saturday
    case sunday = 1

    var name: String { Calendar.current.standaloneWeekdaySymbols[rawValue - 1] }

    var letter: String { Calendar.current.veryShortStandaloneWeekdaySymbols[rawValue - 1] }

    var week: [WeekStart] { (0..<7).map { WeekStart(rawValue: (rawValue - 1 + $0) % 7 + 1)! } }
}
