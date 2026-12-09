import Foundation

struct WallClock: Sendable {
    static let utc = WallClock(zone: .gmt)

    private static let secondsPerDay = 86_400.0
    private static let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
    private static let epochDay: CivilDate = {
        guard let day = CivilDate(year: 1970, month: 1, day: 1) else { preconditionFailure("1970-01-01 is a valid date") }
        return day
    }()

    let zone: TimeZone
    private let calendar: Calendar

    init(zone: TimeZone) {
        self.zone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        self.calendar = calendar
    }

    func floating(_ instant: Date) -> Date {
        instant + TimeInterval(zone.secondsFromGMT(for: instant))
    }

    func instant(floating: Date) -> Date {
        let parts = WallClock.utc.calendar.dateComponents(Self.components, from: floating)
        return calendar.date(from: parts) ?? floating - TimeInterval(zone.secondsFromGMT(for: floating))
    }

    func instant(of day: CivilDate, hour: Int, minute: Int, second: Int) -> Date {
        let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute, second: second)
        return calendar.date(from: parts) ?? Self.floating(of: day)
    }

    func localParts(_ instant: Date) -> DateComponents {
        calendar.dateComponents(Self.components, from: instant)
    }

    static func floating(of day: CivilDate) -> Date {
        Date(timeIntervalSince1970: Double(epochDay.days(until: day)) * secondsPerDay)
    }

    static func day(of floating: Date) -> CivilDate {
        epochDay.adding(days: Int((floating.timeIntervalSince1970 / secondsPerDay).rounded(.down)))
    }
}
