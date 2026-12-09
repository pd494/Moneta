import Foundation
@testable import MonetaCore
import Testing

enum GoogleFixture {
    static let account = AccountID("g1")!
    static let calendar = CalendarID(account: account, remote: "ada@example.com")
    static let zurich = TimeZone(identifier: "Europe/Zurich")!

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/Google")))
    }

    static func event(_ name: String) throws -> Event {
        try event(json: data(name))
    }

    static func event(json: Data) throws -> Event {
        guard case .event(let event, _) = try GoogleEventReply(json: json, in: calendar).outcome else {
            throw ProviderError.rejected("not an event")
        }
        return event
    }

    static func object(_ data: Data) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    static func object(_ json: String) throws -> NSDictionary {
        try object(Data(json.utf8))
    }

    static func instant(_ text: String) -> Date {
        try! Date(text, strategy: .iso8601)
    }

    static func timed(_ start: String, _ end: String, zone: TimeZone = zurich) -> EventTime {
        .timed(try! TimedRange(start: instant(start), end: instant(end), zone: zone))
    }
}
