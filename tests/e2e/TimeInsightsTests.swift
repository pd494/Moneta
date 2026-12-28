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

    @Test func anEventWithoutGuestsIsNotAMeeting() async throws {
        try await google.scoped { made in
            _ = try await google.create(made, "Moneta e2e insights alone", start: at("2041-03-04 09:00", la))
            let report = try await google.moneta.insights.report(
                in: [testCalendar], from: at("2041-03-04", la), to: at("2041-03-05", la), zone: TimeZone(identifier: la)!)
            #expect(report.meetingHours == 0 && report.people.isEmpty && report.colors.isEmpty)
        }
    }
}
