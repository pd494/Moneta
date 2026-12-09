import Foundation
@testable import MonetaCore
import Testing

struct GoogleSettingsTests {
    typealias Fixture = GoogleFixture

    private static func provider(settings: String = Fixture.text("settings"), primary: String = Fixture.text("calendar-primary")) -> (GoogleCalendarProvider, StubBackend) {
        let stub = StubBackend { request in Fixture.path(request).hasSuffix("/settings") ? (200, settings) : (200, primary) }
        return (Fixture.provider(stub), stub)
    }

    @Test func `settings read the zone, week start, event length, clock and working hours`() async throws {
        let (provider, stub) = Self.provider()

        let settings = try await provider.settings()

        #expect(settings.timeZone == Fixture.zurich)
        #expect(settings.weekStart == .monday)
        #expect(settings.defaultEventLength == 45 * 60)
        #expect(settings.clock == .twentyFourHour)
        #expect(settings.workingHours?.periods == [
            try WorkingPeriod(day: .monday, startMinute: 540, endMinute: 1020),
            try WorkingPeriod(day: .tuesday, startMinute: 540, endMinute: 720),
            try WorkingPeriod(day: .tuesday, startMinute: 780, endMinute: 1020),
        ])
        #expect(stub.requests.map(Fixture.path) == ["/calendar/v3/users/me/settings", "/calendar/v3/calendars/primary"])
    }

    @Test func `missing settings fall back to Google's documented defaults`() async throws {
        let (provider, _) = Self.provider(settings: #"{"items":[]}"#, primary: #"{"id":"ada@example.com"}"#)

        let settings = try await provider.settings()

        #expect(settings == ProviderSettings(timeZone: .gmt, weekStart: .sunday, defaultEventLength: 3_600, clock: .twelveHour, workingHours: nil))
    }

    @Test func `working hours that are switched off are not reported`() async throws {
        let off = #"{"id":"ada@example.com","workingHours":{"workingHoursEnabled":false,"availableTimes":[{"dayOfWeek":"monday","periodStart":540,"periodEnd":1020}]}}"#
        let (provider, _) = Self.provider(primary: off)

        #expect(try await provider.settings().workingHours == nil)
    }

    @Test func `the palette lists calendar and event colors in numeric order and drops unreadable ones`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("colors")) }

        let palette = try await Fixture.provider(stub).colors()

        #expect(palette.calendar.map(\.key.rawValue) == ["1", "2", "10"])
        #expect(palette.event.map(\.key.rawValue) == ["1", "2", "11"])
        #expect(palette.event.map(\.key.name) == ["lavender", "sage", "tomato"])
        #expect(palette.event.first?.background.rawValue == "#a4bdfc" && palette.event.first?.foreground.rawValue == "#1d1d1d")
        #expect(Fixture.path(try #require(stub.requests.first)) == "/calendar/v3/colors")
    }

    @Test func `the fake offers settings and colors so callers work without Google`() async throws {
        let harness = try await Harness()

        let settings = try await harness.moneta.settings()
        let palette = try await harness.moneta.palette()

        #expect(settings.workingHours?.periods.count == 5)
        #expect(!palette.calendar.isEmpty && !palette.event.isEmpty)
    }
}
