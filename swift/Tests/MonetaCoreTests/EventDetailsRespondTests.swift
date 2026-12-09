import Foundation
@testable import MonetaCore
import Testing

struct EventDetailsRespondTests {
    static let ana = EmailAddress("ana@example.com")!
    static let me = FakeGoogleRules.me.email

    private func invited(_ harness: Harness) async throws -> EventID {
        let attendees = [
            Attendee(email: Self.ana, response: Response(.accepted), isOrganizer: true),
            Attendee(email: Self.me, isSelf: true),
        ]
        var event = Event(id: .generate(), calendar: Harness.primary, title: "Review", time: try Harness.draft().time)
        event.organizer = Person(email: Self.ana)
        event.attendees = attendees
        harness.fake.deliverRemotely(event)
        try await harness.moneta.syncNow()
        return event.id
    }

    private func answers(_ event: Event?) -> [String] {
        event?.attendees.map { "\($0.email.rawValue) \($0.response.answer.rawValue)" } ?? []
    }

    @Test func `a response patches only the self attendee`() async throws {
        let harness = try await Harness()
        let id = try await invited(harness)

        try await harness.moneta.send(.event(.respond(.event(id), Response(.declined, note: "Away"))))

        let stored = try #require(harness.fake.event(id))
        #expect(answers(stored) == ["ana@example.com accepted", "me@example.com declined"])
        #expect(stored.selfAttendee?.response.note == "Away")
        #expect(harness.fake.performed.last == .respond(stored.address, Response(.declined, note: "Away")))
        #expect(try await harness.agenda().first?.event == stored)
    }

    @Test func `a pending response shows at once, and a remote change to another guest survives it`() async throws {
        let harness = try await Harness()
        let id = try await invited(harness)
        harness.fake.failNext(.transient)

        try await harness.moneta.send(.event(.respond(.event(id), Response(.tentative))))
        let pending = try #require(try await harness.agenda().first)
        #expect(pending.sync == .pending)
        #expect(pending.event.selfAttendee?.response.answer == .tentative)

        harness.fake.mutateRemotely(id) { $0.attendees[0].response = Response(.declined) }
        harness.clock.advance(60)
        try await harness.moneta.syncNow()

        #expect(answers(harness.fake.event(id)) == ["ana@example.com declined", "me@example.com tentative"])
    }

    @Test func `the same answer plans no op, and undo restores the earlier answer`() async throws {
        let harness = try await Harness()
        let id = try await invited(harness)

        let repeated = try await harness.moneta.send(.event(.respond(.event(id), Response(.needsAction))))
        #expect(!repeated.canUndo)
        #expect(try await harness.outbox().isEmpty)

        let receipt = try await harness.moneta.send(.event(.respond(.event(id), Response(.accepted))))
        #expect(harness.fake.event(id)?.selfAttendee?.response.answer == .accepted)
        try await harness.moneta.send(.undo(receipt.id))
        #expect(harness.fake.event(id)?.selfAttendee?.response.answer == .needsAction)
    }

    @Test func `an event without a self attendee cannot be answered`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()

        await #expect(throws: MonetaError.notAnAttendee(id)) {
            try await harness.moneta.send(.event(.respond(.event(id), Response(.accepted))))
        }
    }

    @Test func `the provider rejects a response from a non-guest`() async throws {
        let fake = try FakeCalendarProvider(file: nil)
        let event = Event(id: .generate(), calendar: Harness.primary, title: "Solo", time: try Harness.draft().time)
        _ = try await fake.perform(.insert(event, notify: .none))

        await #expect(throws: ProviderError.rejected("You are not a guest of this event.")) {
            try await fake.perform(.respond(event.address, Response(.accepted)))
        }
    }
}
