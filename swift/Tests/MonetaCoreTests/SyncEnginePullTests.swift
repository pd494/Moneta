import Foundation
@testable import MonetaCore
import Testing

struct SyncEnginePullTests {
    @Test func `an incremental pull applies remote upserts and removals`() async throws {
        let harness = try await Harness()
        let kept = try await harness.create()
        let removed = try await harness.create(Harness.draft(at: Harness.tenth + 3600))
        try await harness.moneta.syncNow()
        let added = Event(id: .generate(), calendar: Harness.team.id, title: "Other device", time: try Harness.draft().time)

        harness.fake.mutateRemotely(kept) { $0.title = "Remote title" }
        _ = try await harness.fake.perform(.delete(EventAddress(calendar: Harness.primary, event: removed), notify: .none))
        _ = try await harness.fake.perform(.insert(added, notify: .none))
        let report = try await harness.moneta.syncNow()

        #expect(report == SyncReport(sent: 0, pulled: 3))
        #expect(try await harness.agenda().map(\.event.title) == ["Other device", "Remote title"])
    }

    @Test func `an expired cursor clears the calendar and pulls it in full`() async throws {
        let harness = try await Harness()
        let kept = try await harness.create()
        let stale = try await harness.create(Harness.draft(at: Harness.tenth + 3600))
        try await harness.moneta.syncNow()

        harness.fake.mutateRemotely(kept) { $0.title = "After expiry" }
        _ = try await harness.fake.perform(.delete(EventAddress(calendar: Harness.primary, event: stale), notify: .none))
        harness.fake.expireCursors()
        let report = try await harness.moneta.syncNow()

        #expect(report == SyncReport(sent: 0, pulled: 1))
        #expect(try await harness.agenda().map(\.event.title) == ["After expiry"])
        #expect(try await harness.moneta.syncNow() == SyncReport(sent: 0, pulled: 0))
    }

    @Test func `a cancelled occurrence is stored as a row without times and leaves with its series`() async throws {
        let harness = try await Harness()
        let daily = try Recurrence(rule: Calendar.RecurrenceRule(calendar: Calendar(identifier: .gregorian), frequency: .daily))
        let series = Event(id: .generate(), calendar: Harness.primary, role: .series(daily), title: "Standup", time: try Harness.draft().time)
        _ = try await harness.fake.perform(.insert(series, notify: .none))
        harness.fake.cancelRemotely(OccurrenceKey(series: series.id, originalStart: .instant(Harness.tenth + 86_400)))

        try await harness.moneta.syncNow()
        #expect(try await cancelledRows(harness) == [series.id.rawValue])

        harness.fake.expireCursors()
        try await harness.moneta.syncNow()
        #expect(try await cancelledRows(harness) == [series.id.rawValue])

        _ = try await harness.fake.perform(.delete(series.address, notify: .none))
        try await harness.moneta.syncNow()
        #expect(try await cancelledRows(harness).isEmpty)
    }

    @Test func `a pending local edit wins over a pull until the provider confirms it`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.failNext(.transient)
        try await harness.edit(id) { $0.title = "Local" }
        harness.fake.mutateRemotely(id) { event in
            event.title = "Remote"
            event.location = "Room 9"
        }

        try await harness.moneta.syncNow()
        let during = try #require(try await harness.agenda().first)
        #expect([during.event.title, during.event.location] == ["Local", "Room 9"])
        #expect(during.sync == .pending)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()
        let after = try #require(try await harness.agenda().first)
        #expect([after.event.title, after.event.location] == ["Local", "Room 9"])
        #expect(after.sync == .synced)
        #expect(harness.fake.event(id)?.title == "Local")
    }

    @Test func `status counts pending, backing-off and failed ops and the last pull of each calendar`() async throws {
        let harness = try await Harness()
        let synced = try await harness.create()
        harness.fake.failNext(.transient)
        let backingOff = try await harness.create()
        try await harness.edit(backingOff) { $0.title = "Waiting" }
        harness.fake.failNext(.rejected)
        try await harness.edit(synced) { $0.title = "Rejected" }
        #expect(try await harness.status() == SyncStatus(pending: 1, backingOff: 1, failed: 1, lastPull: [:]))

        harness.clock.advance(1)
        try await harness.moneta.syncNow()

        let pulledAt = Harness.tenth + 1
        #expect(try await harness.status() == SyncStatus(
            pending: 1, backingOff: 1, failed: 1, lastPull: [Harness.primary: pulledAt, Harness.team.id: pulledAt]
        ))
    }

    private func cancelledRows(_ harness: Harness) async throws -> [String?] {
        try await harness.store.read { reader in
            try RemoteEventRow.fetchAll(reader.db)
                .filter { $0.cancelled && $0.startUtc == nil && $0.body == nil }
                .map(\.seriesId)
        }
    }
}
