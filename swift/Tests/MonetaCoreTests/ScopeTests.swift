import Foundation
@testable import MonetaCore
import Testing

struct ScopeEditTests {
    @Test func `this turns one occurrence of a weekly series that crosses DST into an exception that another device sees`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()

        try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-03 09:00"), .this)) { event in
            event.title = "Moved"
            event.time = Harness.halfHour(at: "2026-11-03 11:00")
        }))

        let expected = [
            "10-20 09:00 Standup", "10-27 09:00 Standup", "11-03 11:00 Moved",
            "11-10 09:00 Standup", "11-17 09:00 Standup", "11-24 09:00 Standup",
        ]
        #expect(try await harness.schedule() == expected)
        #expect(try await harness.schedule(on: harness.anotherDevice()) == expected)
    }

    @Test func `following cuts the series before the occurrence and starts a new series with the remaining count`() async throws {
        let harness = try await Harness()
        let meet = Conference.ready(.googleMeet, join: URL(string: "https://meet.google.com/abc-defg-hij")!, entryPoints: [], notes: nil)
        let id = try await harness.createSeries { $0.conference = meet }
        try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-17 09:00"), .this)) { $0.title = "Special" }))

        let receipt = try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-10 09:00"), .thisAndFollowing)) { event in
            event.title = "Standup v2"
            event.time = Harness.halfHour(at: "2026-11-10 10:00")
        }))

        let next = try #require(receipt.createdEvent)
        let expected = [
            "10-20 09:00 Standup", "10-27 09:00 Standup", "11-03 09:00 Standup",
            "11-10 10:00 Standup v2", "11-17 10:00 Standup v2", "11-24 10:00 Standup v2",
        ]
        #expect(try await harness.schedule() == expected)
        #expect(try await harness.schedule(on: harness.anotherDevice()) == expected)
        guard case .insert(let inserted, _) = harness.fake.performed.last else { Issue.record("the split must end with an insert"); return }
        #expect(inserted.id == next)
        #expect(inserted.conference == .requested(.googleMeet))
    }

    @Test func `the split waits in its series lane, so the new series is never sent before the old one is cut`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        harness.fake.failNext(.transient)

        let receipt = try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-10 09:00"), .thisAndFollowing)) {
            $0.title = "Standup v2"
        }))
        let next = try #require(receipt.createdEvent)
        #expect(try await harness.outbox().map(\.action) == [.patch, .insert])
        #expect(try await harness.schedule().suffix(3) == ["11-10 09:00 Standup v2", "11-17 09:00 Standup v2", "11-24 09:00 Standup v2"])

        harness.clock.advance(60)
        try await harness.moneta.syncNow()

        let sent = harness.fake.performed.dropFirst().map { "\($0.action) \($0.address?.event.description ?? "")" }
        #expect(sent == ["patch \(id)", "patch \(id)", "insert \(next)"])
        #expect(try await harness.outbox().isEmpty)
    }

    @Test func `all renames every occurrence and keeps the times when the time did not change`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let third = Harness.key(id, "2026-11-03 09:00")
        try await harness.moneta.send(.event(.edit(.occurrence(third, .this)) { $0.time = Harness.halfHour(at: "2026-11-03 11:00") }))

        try await harness.moneta.send(.event(.edit(.occurrence(third, .all)) { $0.title = "Sync" }))

        #expect(try await harness.schedule() == [
            "10-20 09:00 Sync", "10-27 09:00 Sync", "11-03 11:00 Sync", "11-10 09:00 Sync", "11-17 09:00 Sync", "11-24 09:00 Sync",
        ])
    }

    @Test func `all shifts the series by how far the occurrence moved, not by its distance from the original start, and drops the moved exception`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let third = Harness.key(id, "2026-11-03 09:00")
        try await harness.moneta.send(.event(.edit(.occurrence(third, .this)) { $0.time = Harness.halfHour(at: "2026-11-03 11:00") }))

        try await harness.moneta.send(.event(.edit(.occurrence(third, .all)) { $0.time = Harness.halfHour(at: "2026-11-03 12:00") }))

        #expect(try await harness.schedule() == [
            "10-20 10:00 Standup", "10-27 10:00 Standup", "11-03 10:00 Standup",
            "11-10 10:00 Standup", "11-17 10:00 Standup", "11-24 10:00 Standup",
        ])
    }

    @Test func `all moves a weekly series across the DST change by whole local days`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()

        try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-10-27 09:00"), .all)) {
            $0.time = Harness.halfHour(at: "2026-11-02 09:00")
        }))

        #expect(try await harness.schedule() == [
            "10-26 09:00 Standup", "11-02 09:00 Standup", "11-09 09:00 Standup",
            "11-16 09:00 Standup", "11-23 09:00 Standup", "11-30 09:00 Standup",
        ])
    }
}

struct ScopeDeleteTests {
    @Test func `this cancels one occurrence, and a pull brings the cancellation to another device`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let other = try await harness.anotherDevice()

        try await harness.moneta.send(.event(.delete(.occurrence(Harness.key(id, "2026-11-03 09:00"), .this))))
        try await other.syncNow()

        let expected = ["10-20 09:00 Standup", "10-27 09:00 Standup", "11-10 09:00 Standup", "11-17 09:00 Standup", "11-24 09:00 Standup"]
        #expect(try await harness.schedule() == expected)
        #expect(try await harness.schedule(on: other) == expected)
    }

    @Test func `following ends the series before the occurrence`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()

        try await harness.moneta.send(.event(.delete(.occurrence(Harness.key(id, "2026-11-10 09:00"), .thisAndFollowing))))

        #expect(try await harness.schedule() == ["10-20 09:00 Standup", "10-27 09:00 Standup", "11-03 09:00 Standup"])
    }

    @Test(arguments: [("2026-11-10 09:00", EditScope.all), ("2026-10-20 09:00", EditScope.thisAndFollowing)])
    func `all, or following from the first occurrence, deletes the whole series`(start: String, scope: EditScope) async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()

        try await harness.moneta.send(.event(.delete(.occurrence(Harness.key(id, start), scope))))

        #expect(try await harness.schedule().isEmpty)
        #expect(harness.fake.event(id) == nil)
    }

    @Test func `an occurrence the rule does not produce is not found`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let key = Harness.key(id, "2026-11-04 09:00")

        await #expect(throws: MonetaError.occurrenceNotFound(key)) {
            try await harness.moneta.send(.event(.delete(.occurrence(key, .this))))
        }
    }
}

struct ScopeUndoTests {
    struct Change: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let command: @Sendable (EventID) -> Command

        static let all = [
            Change(testDescription: "edit this") { id in
                .event(.edit(.occurrence(Harness.key(id, "2026-11-03 09:00"), .this)) { $0.time = Harness.halfHour(at: "2026-11-03 11:00") })
            },
            Change(testDescription: "edit following") { id in
                .event(.edit(.occurrence(Harness.key(id, "2026-11-10 09:00"), .thisAndFollowing)) { $0.title = "Standup v2" })
            },
            Change(testDescription: "edit all") { id in
                .event(.edit(.occurrence(Harness.key(id, "2026-11-10 09:00"), .all)) { $0.time = Harness.halfHour(at: "2026-11-10 10:00") })
            },
            Change(testDescription: "delete this") { id in .event(.delete(.occurrence(Harness.key(id, "2026-11-03 09:00"), .this))) },
            Change(testDescription: "delete following") { id in
                .event(.delete(.occurrence(Harness.key(id, "2026-11-10 09:00"), .thisAndFollowing)))
            },
            Change(testDescription: "delete all") { id in .event(.delete(.occurrence(Harness.key(id, "2026-11-10 09:00"), .all))) },
        ]
    }

    @Test(arguments: Change.all)
    func `undo restores the series on this device and at the provider`(change: Change) async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let original = try await harness.schedule()

        let receipt = try await harness.moneta.send(change.command(id))
        #expect(try await harness.schedule() != original)
        try await harness.moneta.send(.undo(receipt.id))

        #expect(try await harness.schedule() == original)
        #expect(try await harness.schedule(on: harness.anotherDevice()) == original)
    }
}
