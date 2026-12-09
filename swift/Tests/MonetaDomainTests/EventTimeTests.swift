import Foundation
import MonetaDomain
import Testing

struct EventTimeTests {
    let start = Date(timeIntervalSince1970: 1_797_000_000)

    @Test func `a timed range must end after it starts`() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Zurich"))
        #expect(throws: DomainError.endNotAfterStart) { try TimedRange(start: start, end: start, zone: zone) }
        #expect(throws: DomainError.endNotAfterStart) { try TimedRange(start: start, end: start - 60, zone: zone) }
        #expect(try TimedRange(start: start, end: start + 60, zone: zone).hasOneZone)
    }

    @Test func `a timed range keeps separate start and end zones`() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let flight = try TimedRange(start: start, end: start + 6 * 3600, startZone: newYork, endZone: losAngeles)

        let decoded = try JSONDecoder().decode(TimedRange.self, from: JSONEncoder().encode(flight))

        #expect(decoded.startZone == newYork)
        #expect(decoded.endZone == losAngeles)
        #expect(!decoded.hasOneZone)
    }

    @Test func `a single all-day event ends on the next day exclusive`() throws {
        let newYearsEve = try #require(CivilDate("2026-12-31"))
        let range = DayRange(day: newYearsEve)
        #expect(range.endExclusive == CivilDate("2027-01-01"))
        #expect(range.dayCount == 1)
    }

    @Test func `a multi-day all-day range counts days up to the exclusive end`() throws {
        let range = try DayRange(first: #require(CivilDate("2028-02-28")), endExclusive: #require(CivilDate("2028-03-02")))
        #expect(range.dayCount == 3)
    }

    @Test func `an all-day range must end after its first day`() throws {
        let day = try #require(CivilDate(year: 2026, month: 12, day: 10))
        #expect(throws: DomainError.endNotAfterStart) { try DayRange(first: day, endExclusive: day) }
        #expect(throws: DomainError.endNotAfterStart) { try DayRange(first: day, endExclusive: day.adding(days: -1)) }
    }

    @Test(arguments: ["2026-02-29", "2026-13-01", "2026-12-32", "26-12-10", "2026-1-10", "2026-12-10T09:00:00Z"])
    func `invalid civil dates are rejected`(text: String) {
        #expect(CivilDate(text) == nil)
    }

    @Test(arguments: ["2028-02-29", "0999-01-05"])
    func `civil dates print as they parse`(text: String) {
        #expect(CivilDate(text)?.description == text)
    }

    @Test func `stored all-day times cannot carry a timed end or end before they start`() {
        let mixed = #"{"allDay":{"_0":{"first":"2026-12-10","endExclusive":"2026-12-10T10:00:00Z"}}}"#
        let reversed = #"{"allDay":{"_0":{"first":"2026-12-11","endExclusive":"2026-12-10"}}}"#
        let valid = #"{"allDay":{"_0":{"first":"2026-12-10","endExclusive":"2026-12-11"}}}"#

        #expect(throws: (any Error).self) { try JSONDecoder().decode(EventTime.self, from: Data(mixed.utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(EventTime.self, from: Data(reversed.utf8)) }
        #expect(throws: Never.self) { try JSONDecoder().decode(EventTime.self, from: Data(valid.utf8)) }
    }
}
