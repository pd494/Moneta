import Foundation
@testable import MonetaCore
import Testing

struct GoogleFreeBusyTests {
    typealias Fixture = GoogleFixture

    private static let window = DateInterval(start: Fixture.instant("2026-12-14T00:00:00Z"), end: Fixture.instant("2026-12-15T00:00:00Z"))

    private static func subject(_ email: String) -> FreeBusySubject { .person(EmailAddress(email)!) }

    @Test func `a query posts the window and every subject id`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("freebusy")) }
        let query = try FreeBusyQuery(subjects: [.calendar(Fixture.calendar), Self.subject("free@example.com")], window: Self.window)

        _ = try await Fixture.provider(stub).freeBusy(query)

        let request = try #require(stub.requests.first)
        #expect(request.method == "POST" && Fixture.path(request) == "/calendar/v3/freeBusy")
        let expected: NSDictionary = [
            "timeMin": "2026-12-14T00:00:00Z", "timeMax": "2026-12-15T00:00:00Z",
            "items": [["id": "ada@example.com"], ["id": "free@example.com"]],
        ]
        #expect(try Fixture.object(request.body) == expected)
    }

    @Test func `busy blocks come back per subject in the order asked, with and without fractional seconds`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("freebusy")) }
        let query = try FreeBusyQuery(subjects: [Self.subject("free@example.com"), .calendar(Fixture.calendar)], window: Self.window)

        let entries = try await Fixture.provider(stub).freeBusy(query)

        #expect(entries.map(\.subject) == query.subjects)
        #expect(entries[0].outcome == .busy([]))
        #expect(entries[1].outcome == .busy([
            DateInterval(start: Fixture.instant("2026-12-14T09:00:00Z"), end: Fixture.instant("2026-12-14T10:00:00Z")),
            DateInterval(start: Fixture.instant("2026-12-14T13:30:00Z"), end: Fixture.instant("2026-12-14T14:00:00Z")),
        ]))
    }

    @Test func `a subject Google cannot answer for is reported without failing the others`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("freebusy")) }
        let query = try FreeBusyQuery(
            subjects: [Self.subject("ghost@example.com"), Self.subject("team@example.com"), Self.subject("nobody@example.com")],
            window: Self.window
        )

        let entries = try await Fixture.provider(stub).freeBusy(query)

        #expect(entries.map(\.outcome) == [
            .unavailable(.notFound), .unavailable(.groupTooBig), .unavailable(.other("Google sent no answer.")),
        ])
    }

    @Test func `a query without subjects is refused before any request`() {
        #expect(throws: DomainError.noFreeBusySubjects) { try FreeBusyQuery(subjects: [], window: Self.window) }
    }

    @Test func `a failed request throws like any other call`() async throws {
        let stub = StubBackend { _ in (503, Fixture.error(503, "backendError", "Try later")) }
        let query = try FreeBusyQuery(subjects: [Self.subject("free@example.com")], window: Self.window)

        await #expect(throws: ProviderError.transient("Google failed: Try later")) { try await Fixture.provider(stub).freeBusy(query) }
    }

    @Test func `the fake answers busy blocks for events and not found for strangers`() async throws {
        let harness = try await Harness()
        _ = try await harness.create()
        let query = try FreeBusyQuery(
            subjects: [.calendar(Harness.primary), Self.subject("stranger@example.com")], window: Harness.week
        )

        let entries = try await harness.moneta.freeBusy(query)

        #expect(entries[0].outcome == .busy([DateInterval(start: Harness.tenth, duration: 1800)]))
        #expect(entries[1].outcome == .unavailable(.notFound))
    }
}
