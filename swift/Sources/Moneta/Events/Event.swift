import Foundation

package struct Event: Codable {
    package enum Time: Codable {
        case day(DateComponents)
        case moment(Date, zone: String?)

        private enum Keys: String, CodingKey {
            case date, dateTime, timeZone
        }

        package init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            if let text = try container.decodeIfPresent(String.self, forKey: .date) {
                let parts = text.split(separator: "-").compactMap { Int($0) }
                guard parts.count == 3 else {
                    throw DecodingError.dataCorruptedError(forKey: .date, in: container, debugDescription: text)
                }
                self = .day(DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            } else {
                self = .moment(
                    try container.decode(Date.self, forKey: .dateTime), zone: try container.decodeIfPresent(String.self, forKey: .timeZone))
            }
        }

        package func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            switch self {
            case .day(let day):
                try container.encode(day.text, forKey: .date)
            case .moment(let date, let zone):
                try container.encode(date, forKey: .dateTime)
                try container.encodeIfPresent(zone, forKey: .timeZone)
            }
        }

        package var isDay: Bool {
            if case .day = self { true } else { false }
        }

        package var zone: TimeZone? {
            if case .moment(_, let identifier?) = self { TimeZone(identifier: identifier) } else { nil }
        }

        package func instant(in zone: TimeZone) -> Date {
            switch self {
            case .day(let day): Calendar.gregorian(zone).date(from: day)!
            case .moment(let date, _): date
            }
        }
    }

    package let id: String
    package let status: String?
    package let summary: String?
    package let description: String?
    package let location: String?
    package let start: Time
    package let end: Time
    package let recurrence: [String]?
    package let recurringEventId: String?
    package let originalStartTime: Time?
    package let iCalUID: String?
    package let htmlLink: String?
    package var calendar: String?
}

extension DateComponents {
    package var text: String { String(format: "%04d-%02d-%02d", year!, month!, day!) }
}

extension Calendar {
    package static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    package func adding(days: Int, to date: Date) -> Date {
        self.date(byAdding: .day, value: days, to: date)!
    }

    func days(from start: Date, to end: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: start), to: startOfDay(for: end)).day!
    }
}
