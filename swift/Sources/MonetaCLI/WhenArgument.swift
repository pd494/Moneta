import ArgumentParser
import Foundation
import MonetaCore

extension When {
    static func argument(_ text: String, now: Date = .now) throws -> When {
        guard let parsed = When.parse(text, now: now, zone: .current) else {
            throw ValidationError("\(text) is not a date or time such as fri 1pm, tomorrow, 2026-12-10 or 2026-12-10T09:00:00-08:00.")
        }
        return parsed
    }

    var startInstant: Date {
        switch self {
        case .instant(let instant): instant
        case .day(let day): Self.startOfDay(day)
        }
    }

    var rangeEndInstant: Date {
        switch self {
        case .instant(let instant): instant
        case .day(let day): Self.startOfDay(day.adding(days: 1))
        }
    }

    var civilDay: CivilDate {
        switch self {
        case .day(let day): day
        case .instant(let instant): Self.civilDay(of: instant)
        }
    }

    private static func startOfDay(_ day: CivilDate) -> Date {
        guard let start = Calendar.current.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) else {
            preconditionFailure("\(day) is a valid calendar date")
        }
        return start
    }

    private static func civilDay(of instant: Date) -> CivilDate {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: instant)
        guard let year = parts.year, let month = parts.month, let day = parts.day, let civil = CivilDate(year: year, month: month, day: day) else {
            preconditionFailure("a calendar instant has a valid date")
        }
        return civil
    }
}
