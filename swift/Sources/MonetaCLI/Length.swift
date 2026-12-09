import ArgumentParser
import Foundation

enum Length {
    static func seconds(_ text: String) throws -> TimeInterval {
        guard let match = text.wholeMatch(of: /(?:(\d+)d)?(?:(\d+)h)?(?:(\d+)m)?/) else {
            throw ValidationError("\(text) is not a length such as 45m or 1h30m.")
        }
        let parts = [(match.1, 86_400), (match.2, 3_600), (match.3, 60)]
        let seconds = parts.reduce(0) { $0 + (Int($1.0 ?? "") ?? 0) * $1.1 }
        guard seconds > 0 else { throw ValidationError("\(text) is not a length such as 45m or 1h30m.") }
        return TimeInterval(seconds)
    }
}
