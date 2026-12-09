import Foundation
@testable import MonetaCore
import Testing

extension Harness {
    func remoteEventCalendars() async throws -> [String: String] {
        try await store.read { reader in
            Dictionary(uniqueKeysWithValues: try RemoteEventRow.fetchAll(reader.db).map { ($0.id, $0.calendar) })
        }
    }
}

struct CalendarsEventPlacementTests {
    @Test func `a move keeps the event id and moves the remote row`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()

        try await harness.moneta.send(.event(.move(id, to: Harness.team.id)))

        #expect(harness.fake.event(id)?.calendar == Harness.team.id)
        #expect(try await harness.remoteEventCalendars() == [id.rawValue: "team"])
        let shown = try #require(try await harness.agenda().first)
        #expect(shown.event.id == id)
        #expect(shown.calendar.id == Harness.team.id)
        #expect(shown.sync == .synced)
    }

    @Test func `a pending move shows the event in its new calendar before the provider confirms`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.failNext(.transient)

        try await harness.moneta.send(.event(.move(id, to: Harness.team.id)))

        let shown = try #require(try await harness.agenda().first)
        #expect(shown.calendar.id == Harness.team.id)
        #expect(shown.sync == .pending)
        #expect(harness.fake.event(id)?.calendar == Harness.primary)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()
        #expect(try await harness.agenda().map(\.sync) == [.synced])
        #expect(harness.fake.event(id)?.calendar == Harness.team.id)
    }

    @Test func `a move made on another device reaches this one without losing the event`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        try await harness.moneta.syncNow()

        _ = try await harness.fake.perform(.move(EventAddress(calendar: Harness.primary, event: id), to: Harness.team.id, notify: .none))
        try await harness.moneta.syncNow()

        let shown = try #require(try await harness.agenda().first)
        #expect(shown.event.id == id)
        #expect(shown.calendar.id == Harness.team.id)
        #expect(try await harness.agenda().count == 1)
    }

    @Test func `undo moves the event back`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        let receipt = try await harness.moneta.send(.event(.move(id, to: Harness.team.id)))

        try await harness.moneta.send(.undo(receipt.id))

        #expect(try await harness.agenda().map(\.calendar.id) == [Harness.primary])
        #expect(harness.fake.event(id)?.calendar == Harness.primary)
    }

    @Test func `a move into the same calendar does nothing, and an unknown calendar is rejected`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        let unknown = CalendarID(account: FakeCalendarProvider.account, remote: "nowhere")

        await #expect(throws: MonetaError.calendarNotFound(unknown)) {
            try await harness.moneta.send(.event(.move(id, to: unknown)))
        }
        try await harness.moneta.send(.event(.move(id, to: Harness.primary)))
        #expect(harness.fake.performed.filter { $0.action == .move }.isEmpty)
    }

    @Test func `a copy gets a new id in the other calendar and leaves the original`() async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.notes = "Bring slides"
        draft.attendees = [Attendee(email: try #require(EmailAddress("sam@example.com")))]
        let original = try await harness.create(draft)

        let receipt = try await harness.moneta.send(.event(.duplicate(original, into: Harness.team.id)))

        let copyID = try #require(receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first)
        #expect(copyID != original)
        let events = try await harness.agenda()
        #expect(Set(events.map(\.event.id)) == [original, copyID])
        let copy = try #require(events.first { $0.event.id == copyID })
        #expect(copy.calendar.id == Harness.team.id)
        #expect(copy.event.title == "Demo")
        #expect(copy.event.notes == "Bring slides")
        #expect(copy.event.attendees.isEmpty)
        #expect(harness.fake.event(original)?.calendar == Harness.primary)
    }

    @Test func `a duplicate in place is a second event with the same title and a new id`() async throws {
        let harness = try await Harness()
        let original = try await harness.create()

        try await harness.moneta.send(.event(.duplicate(original, into: Harness.primary)))

        let events = try await harness.agenda()
        #expect(events.count == 2)
        #expect(Set(events.map(\.event.id)).count == 2)
        #expect(events.map(\.event.title) == ["Demo", "Demo"])
        #expect(events.map(\.calendar.id) == [Harness.primary, Harness.primary])
    }

    @Test func `undo removes a copy`() async throws {
        let harness = try await Harness()
        let original = try await harness.create()
        let receipt = try await harness.moneta.send(.event(.duplicate(original, into: Harness.team.id)))

        try await harness.moneta.send(.undo(receipt.id))

        #expect(try await harness.agenda().map(\.event.id) == [original])
    }
}
