import Foundation
@testable import MonetaCore
import Testing

struct SyncEngineDrainTests {
    @Test func `ops of one lane reach the provider in order, and another lane does not wait for them`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.transient)
        let first = try await harness.create()
        try await harness.edit(first) { $0.title = "Renamed" }
        let second = try await harness.create()
        #expect(harness.fake.event(first) == nil)
        #expect(harness.fake.event(second) != nil)

        harness.clock.advance(60)
        try await harness.moneta.syncNow()

        let sent = harness.fake.performed.map { "\($0.action) \($0.address.map { $0.event.description } ?? "")" }
        #expect(sent == ["insert \(first)", "insert \(second)", "insert \(first)", "patch \(first)"])
        #expect(harness.fake.event(first)?.title == "Renamed")
    }

    @Test func `concurrent sends share one drain, so each op reaches the provider once`() async throws {
        let harness = try await Harness()

        try await withThrowingTaskGroup { group in
            for hour in 0..<8 {
                group.addTask { _ = try await harness.create(Harness.draft(at: Harness.tenth + Double(hour) * 3600)) }
            }
            try await group.waitForAll()
        }

        #expect(harness.fake.performed.count == 8)
        #expect(try await harness.outbox().isEmpty)
    }

    struct Delay: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let fault: FakeFault
        let jitter: Double
        let seconds: TimeInterval

        static let all = [
            Delay(testDescription: "first backoff", fault: .transient, jitter: 1, seconds: 2),
            Delay(testDescription: "jitter shortens it", fault: .transient, jitter: 0.5, seconds: 1),
            Delay(testDescription: "Retry-After wins", fault: .throttled(retryAfter: 30), jitter: 0.5, seconds: 30),
        ]
    }

    @Test(arguments: Delay.all)
    func `a transient failure sets the next attempt`(delay: Delay) async throws {
        let harness = try await Harness(clock: TestClock(jitter: delay.jitter))
        harness.fake.failNext(delay.fault)

        _ = try await harness.create()

        let item = try #require(try await harness.outbox().first)
        #expect(item.delivery == .backingOff(until: Harness.tenth + delay.seconds))
        #expect(item.attempts == 1)
        #expect(try await harness.status().backingOff == 1)
    }

    @Test func `backoff doubles after each transient failure and the op waits for its time`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.transient, times: 2)
        _ = try await harness.create()

        harness.clock.advance(1.9)
        try await harness.moneta.syncNow()
        #expect(harness.fake.performed.count == 1)

        harness.clock.advance(0.1)
        try await harness.moneta.syncNow()
        #expect(harness.fake.performed.count == 2)
        #expect(try await harness.outbox().map(\.delivery) == [.backingOff(until: Harness.tenth + 2 + 4)])
        #expect(try await harness.outbox().map(\.lastError) == ["Injected transient fault"])

        harness.clock.advance(4)
        try await harness.moneta.syncNow()
        #expect(harness.fake.performed.count == 3)
        #expect(try await harness.outbox().isEmpty)
        #expect(try await harness.agenda().map(\.sync) == [.synced])
    }

    @Test func `a permanent failure fails the rest of its plan and takes the plan out of the agenda`() async throws {
        let harness = try await Harness()
        let event = Event(id: .generate(), calendar: Harness.primary, title: "Two steps", time: try Harness.draft().time)
        var renamed = event
        renamed.title = "Renamed"
        let plan = Plan(
            lane: .event(event.id),
            ops: [.insert(event, notify: .none), .patch(event.address, EventPatch(from: event, to: renamed), notify: .none)],
            undo: nil,
            created: [.event(event.id)]
        )
        harness.fake.failNext(.rejected)

        try await harness.store.send { try $0.append(plan, receipt: ReceiptID("r1")!) }
        try await harness.moneta.syncNow()

        #expect(try await harness.outbox().map(\.delivery) == [.failed, .failed])
        #expect(try await harness.outbox().map(\.lastError) == ["Injected permanent fault", "Injected permanent fault"])
        #expect(harness.fake.performed.count == 1)
        #expect(try await harness.agenda().isEmpty)
        #expect(try await harness.status().failed == 2)
    }

    @Test func `a failed op blocks its lane until it is dropped, then the waiting op is sent`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.failNext(.rejected)
        try await harness.edit(id) { $0.title = "Rejected" }
        try await harness.edit(id) { $0.location = "Room 4" }
        #expect(try await harness.outbox().map(\.delivery) == [.failed, .pending])
        #expect(harness.fake.performed.count == 2)

        let failed = try #require(try await harness.outbox().first)
        try await harness.moneta.drop(failed.id)

        #expect(try await harness.outbox().isEmpty)
        #expect(harness.fake.event(id)?.title == "Demo")
        #expect(harness.fake.event(id)?.location == "Room 4")
        #expect(try await harness.agenda().map(\.sync) == [.synced])
    }

    @Test func `retrying a failed op sends it again`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        harness.fake.failNext(.rejected)
        try await harness.edit(id) { $0.title = "Renamed" }
        let failed = try #require(try await harness.outbox().first)

        try await harness.moneta.retry(failed.id)

        #expect(try await harness.outbox().isEmpty)
        #expect(harness.fake.event(id)?.title == "Renamed")
        #expect(try await harness.agenda().map(\.sync) == [.synced])
    }

    @Test func `retry and drop refuse an op that has not failed`() async throws {
        let harness = try await Harness()
        harness.fake.failNext(.transient)
        _ = try await harness.create()
        let waiting = try #require(try await harness.outbox().first)

        await #expect(throws: MonetaError.noFailedOp(waiting.id)) { try await harness.moneta.retry(waiting.id) }
        await #expect(throws: MonetaError.noFailedOp(waiting.id)) { try await harness.moneta.drop(waiting.id) }
        #expect(try await harness.outbox().map(\.id) == [waiting.id])
    }

    @Test func `ops the provider applied before a crash are resent after a restart and converge`() async throws {
        let files = URL.temporaryDirectory.appending(path: "moneta-\(UUID())")
        defer { try? FileManager.default.removeItem(at: files) }

        let (id, created) = try await crashThenRestart(files) { try await $0.create() }
        #expect(try await created.agenda().map(\.event) == [try #require(created.fake.event(id))])

        let (_, edited) = try await crashThenRestart(files) { try await $0.edit(id) { $0.title = "Renamed" } }
        #expect(edited.fake.event(id)?.title == "Renamed")
        #expect(try await edited.agenda().map(\.event) == [try #require(edited.fake.event(id))])

        let (_, deleted) = try await crashThenRestart(files) { try await $0.moneta.send(.event(.delete(.event(id)))) }
        #expect(deleted.fake.event(id) == nil)
        #expect(try await deleted.agenda().isEmpty)
    }

    private func crashThenRestart<T>(_ files: URL, _ act: (Harness) async throws -> T) async throws -> (T, Harness) {
        let before = try await Harness(files: files)
        before.fake.failNext(.crashAfterApply)
        let result = try await act(before)
        #expect(try await before.outbox().count == 1)

        let after = try await Harness(files: files)
        after.clock.advance(60)
        try await after.moneta.syncNow()
        #expect(try await after.outbox().isEmpty)
        return (result, after)
    }
}
