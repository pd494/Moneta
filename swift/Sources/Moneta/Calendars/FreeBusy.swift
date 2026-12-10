import Foundation

package struct FreeBusy: Codable {
    package struct Interval: Codable {
        package let start: Date
        package let end: Date
    }

    package struct Failure: Codable {
        package let reason: String
    }

    package struct Entry: Codable {
        package let busy: [Interval]
        package let errors: [Failure]?
    }

    package let calendars: [String: Entry]
}

extension Moneta {
    package func freeBusy(of calendars: [String], from start: Date, to end: Date) async throws -> FreeBusy {
        let items = calendars.map { JSON.object(["id": .string($0)]) }
        let body: JSON = ["timeMin": .string(start.formatted(.iso8601)), "timeMax": .string(end.formatted(.iso8601)), "items": .array(items)]
        return try await google("POST", "freeBusy", body: body, as: FreeBusy.self)
    }
}

extension Date {
    package func formatted(in zone: TimeZone) -> String {
        formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone))
    }
}
