import Foundation

enum RecurrenceDateText {
    static func isDay(_ text: String) -> Bool { text.count == 8 }

    static func parseDay(_ text: String) -> CivilDate? {
        guard let digits = numbers(text, widths: [4, 2, 2]) else { return nil }
        return CivilDate(year: digits[0], month: digits[1], day: digits[2])
    }

    static func parseDateTime(_ text: String, floatingZone: TimeZone) -> Date? {
        let isUTC = text.hasSuffix("Z")
        let body = isUTC ? String(text.dropLast()) : text
        let halves = body.split(separator: "T", omittingEmptySubsequences: false)
        guard halves.count == 2,
              let day = parseDay(String(halves[0])),
              let time = numbers(String(halves[1]), widths: [2, 2, 2]),
              time[0] < 24, time[1] < 60, time[2] < 60 else { return nil }
        return WallClock(zone: isUTC ? .gmt : floatingZone).instant(of: day, hour: time[0], minute: time[1], second: time[2])
    }

    static func format(_ day: CivilDate) -> String {
        String(format: "%04d%02d%02d", day.year, day.month, day.day)
    }

    static func format(_ instant: Date, in zone: TimeZone) -> String {
        let parts = WallClock(zone: zone).localParts(instant)
        return String(
            format: "%04d%02d%02dT%02d%02d%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }

    static func formatUTC(_ instant: Date) -> String {
        format(instant, in: .gmt) + "Z"
    }

    private static func numbers(_ text: String, widths: [Int]) -> [Int]? {
        guard text.count == widths.reduce(0, +), text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        var rest = Substring(text)
        var values: [Int] = []
        for width in widths {
            guard let value = Int(rest.prefix(width)) else { return nil }
            values.append(value)
            rest = rest.dropFirst(width)
        }
        return values
    }
}
