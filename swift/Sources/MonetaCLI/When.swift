import ArgumentParser
import Foundation
import MonetaCore

enum When {
    static func day(_ text: String) throws -> CivilDate {
        guard let day = CivilDate(text) else { throw ValidationError("\(text) is not a YYYY-MM-DD date.") }
        return day
    }

    static func instant(_ text: String) throws -> Date {
        if let day = CivilDate(text) { return start(of: day) }
        guard let date = try? Date(text, strategy: .iso8601) else {
            throw ValidationError("\(text) is not YYYY-MM-DD or an ISO 8601 instant such as 2026-12-10T09:00:00-08:00.")
        }
        return date
    }

    static func rangeEnd(_ text: String) throws -> Date {
        if let day = CivilDate(text) { return start(of: day.adding(days: 1)) }
        return try instant(text)
    }

    static func seconds(_ text: String) throws -> TimeInterval {
        guard let match = text.wholeMatch(of: /(?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?/) else {
            throw ValidationError("\(text) is not a length such as 45m or 1h30m.")
        }
        let parts = [(match.1, 86_400), (match.2, 3_600), (match.3, 60)]
        let seconds = parts.reduce(0) { $0 + (Int($1.0 ?? "") ?? 0) * $1.1 }
        guard seconds > 0 else { throw ValidationError("\(text) is not a length such as 45m or 1h30m.") }
        return TimeInterval(seconds)
    }

    private static func start(of day: CivilDate) -> Date {
        Calendar.current.date(from: DateComponents(year: day.year, month: day.month, day: day.day))!
    }
}
