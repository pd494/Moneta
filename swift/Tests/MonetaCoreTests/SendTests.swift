import Foundation
@testable import MonetaCore
import Testing

struct SendTests {
    @Test func `a created event shows as pending, then as synced once the provider confirms it`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.transient)
        let id = try await harness.create()
        var updates = harness.moneta.agenda(in: Harness.week).makeAsyncIterator()

        let pending = try #require(await updates.next()).occurrences
        #expect(pending.map(\.id) == [.event(id)])
        #expect(pending.map(\.sync) == [.pending])
        #expect(harness.fake.event(id) == nil)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()
        let synced = try #require(await updates.next()).occurrences
        #expect(synced.map(\.sync) == [.synced])
        #expect(harness.fake.event(id)?.title == "Demo")
    }

    @Test func `an edit sends only the touched fields, so a remote change to another field survives`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.mutateRemotely(id) { $0.location = "Room 4" }

        try await harness.edit(id) { $0.title = "Renamed" }

        #expect(harness.fake.event(id)?.title == "Renamed")
        #expect(harness.fake.event(id)?.location == "Room 4")
        let shown = try #require(try await harness.agenda().first)
        #expect(shown.event.title == "Renamed")
        #expect(shown.event.location == "Room 4")
        #expect(shown.sync == .synced)
    }

    @Test func `a deleted event leaves the agenda and the provider`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()

        try await harness.moneta.send(.event(.delete(.event(id))))

        #expect(try await harness.agenda().isEmpty)
        #expect(harness.fake.event(id) == nil)
    }

    @Test func `undo reverses a delete, an edit and a create, once each`() async throws {
        let harness = try await Harness()
        let created = try await harness.moneta.send(.event(.create(Harness.draft())))
        let id = try #require(try await harness.agenda().first).event.id
        let edited = try await harness.edit(id) { $0.title = "Renamed" }
        let deleted = try await harness.moneta.send(.event(.delete(.event(id))))

        try await harness.moneta.send(.undo(deleted.id))
        #expect(try await harness.agenda().map(\.event.title) == ["Renamed"])
        try await harness.moneta.send(.undo(edited.id))
        #expect(try await harness.agenda().map(\.event.title) == ["Demo"])
        #expect(harness.fake.event(id)?.title == "Demo")
        try await harness.moneta.send(.undo(created.id))
        #expect(try await harness.agenda().isEmpty)
        #expect(harness.fake.event(id) == nil)

        await #expect(throws: MonetaError.receiptNotFound(created.id)) {
            try await harness.moneta.send(.undo(created.id))
        }
    }

    @Test func `a rejected op leaves the fold and marks the event failed, and later ops in its lane wait behind it`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.failNext(.rejected)

        try await harness.edit(id) { $0.title = "Renamed" }
        let afterFailure = try #require(try await harness.agenda().first)
        #expect(afterFailure.event.title == "Demo")
        #expect(afterFailure.sync == .failed)

        try await harness.edit(id) { $0.location = "Room 4" }
        let waiting = try #require(try await harness.agenda().first)
        #expect(waiting.event.title == "Demo")
        #expect(waiting.event.location == "Room 4")
        #expect(waiting.sync == .failed)
        #expect(harness.fake.event(id)?.location == nil)
    }

    @Test func `the agenda shows an event that a pending edit moves into the range`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        let twentieth = Harness.tenth.addingTimeInterval(10 * 86_400)
        let moved = EventTime.timed(try TimedRange(start: twentieth, end: twentieth + 1800, zone: Harness.zurich))
        harness.fake.failNext(.transient)

        try await harness.edit(id) { $0.time = moved }

        let day = DateInterval(start: twentieth.addingTimeInterval(-3600), duration: 86_400)
        #expect(try await harness.agenda(day).map(\.id) == [.event(id)])
        #expect(try await harness.agenda(day).map(\.sync) == [.pending])
        #expect(try await harness.agenda(DateInterval(start: Harness.tenth, duration: 3600)).isEmpty)
    }

    @Test func `a repeated insert after a crash gets 409 from the provider and counts as success`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.crashAfterApply)
        let id = try await harness.create()
        #expect(harness.fake.event(id) != nil)
        #expect(try await harness.agenda().map(\.sync) == [.pending])

        harness.clock.advance(60)
        try await harness.moneta.syncNow()

        #expect(try await harness.agenda().map(\.sync) == [.synced])
    }
}
