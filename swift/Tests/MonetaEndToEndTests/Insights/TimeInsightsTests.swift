import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct InsightsEndToEndTests {
    let google: Google
    let la = "America/Los_Angeles"

    init() async throws {
        google = try await Google()
    }

    @Test func hoursFollowGoogleRulesForAnswersGuestsColorsDaylightSavingAndTheWindow() async throws {
        try await google.scoped { made in
            let zone = TimeZone(identifier: la)!
            func meeting(_ name: String, _ start: String, _ end: String, _ guests: [String], color: String? = nil) async throws -> Event {
                try await google.create(
                    made, "Moneta e2e insights \(name)", start: at(start, la),
                    edit { $0.end = at(end, self.la); $0.guests = guests; $0.meet = false; $0.colorId = color; $0.startZone = zone; $0.endZone = zone })
            }
            _ = try await meeting("one", "2041-03-04 09:00", "2041-03-04 10:30", ["sam@example.com"], color: "5")
            _ = try await meeting("group", "2041-03-04 10:00", "2041-03-04 12:00", ["kim@example.com", "lee@example.com"])
            let declined = try await meeting("declined", "2041-03-04 15:00", "2041-03-04 16:00", [testCalendar, "ann@example.com"])
            _ = try await meeting("pending", "2041-03-04 17:00", "2041-03-04 19:00", [testCalendar, "ann@example.com"])
            _ = try await meeting("spring", "2041-03-09 23:00", "2041-03-10 05:00", ["sam@example.com"])
            _ = try await google.moneta.respond(to: declined.id, in: testCalendar, .declined)

            let result = try await google.moneta.insights(in: [testCalendar], from: at("2041-03-04", la), to: at("2041-03-10 03:00", la), zone: zone)
            #expect(result.meetingHours == 6)
            #expect(result.oneOnOneHours == 4.5)
            #expect(result.groupHours == 1.5)
            #expect(result.needResponseHours == 2)
            #expect(result.focusHours == 0)
            #expect(result.people.map(\.name) == ["sam@example.com", "kim@example.com", "lee@example.com"])
            #expect(result.people.map(\.hours) == [4.5, 2, 2])

            let entry = try await google.get("users/me/calendarList/\(google.moneta.segment(testCalendar))")
            let palette = try await google.get("colors")
            #expect(result.colors.map(\.name) == [value(entry, "backgroundColor"), value(palette, "event", "5", "background")])
            #expect(result.colors.map(\.hours) == [5, 1.5])
        }
    }
}
