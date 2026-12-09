import Foundation
@testable import MonetaCore
import Synchronization
import Testing

struct Harness {
    static let zurich = TimeZone(identifier: "Europe/Zurich")!
    static let primary = FakeCalendarProvider.primary.id
    static let team = CalendarEntry(
        id: CalendarID(account: FakeCalendarProvider.account, remote: "team"),
        name: "Team", timeZone: zurich, access: .writer, isPrimary: false
    )
    static let tenth = try! Date("2026-12-10T08:00:00Z", strategy: .iso8601)
    static let week = DateInterval(start: tenth.addingTimeInterval(-86_400), duration: 7 * 86_400)

    let clock: TestClock
    let store: Store
    let fake: FakeCalendarProvider
    let moneta: Moneta

    init(files directory: URL? = nil, clock: TestClock = TestClock()) async throws {
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        self.clock = clock
        store = try Store(file: directory?.appending(path: "moneta.sqlite"))
        fake = try FakeCalendarProvider(file: directory?.appending(path: "fake.json"), calendars: [FakeCalendarProvider.primary, Self.team])
        moneta = try await Moneta.open(store: store, provider: fake, records: fake, clock: clock.sync)
    }

    static func draft(at start: Date = tenth, in calendar: CalendarID = primary) throws -> EventDraft {
        EventDraft(calendar: calendar, title: "Demo", time: .timed(try TimedRange(start: start, end: start + 1800, zone: zurich)))
    }

    func create(_ draft: EventDraft? = nil) async throws -> EventID {
        let receipt = try await moneta.send(.event(.create(draft ?? Self.draft())))
        return try #require(receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first)
    }

    @discardableResult
    func edit(_ id: EventID, _ change: @escaping @Sendable (inout Event) -> Void) async throws -> Receipt {
        try await moneta.send(.event(.edit(.event(id), change)))
    }

    func agenda(_ range: DateInterval = week) async throws -> [Occurrence] {
        try #require(await moneta.agenda(in: range).first { _ in true }).occurrences
    }

    func outbox() async throws -> [OutboxItem] {
        try #require(await moneta.outbox().first { _ in true })
    }

    func status() async throws -> SyncStatus {
        try #require(await moneta.status().first { _ in true })
    }
}

final class TestClock: Sendable {
    let jitter: Double
    private let current = Mutex(Harness.tenth)

    init(jitter: Double = 1) { self.jitter = jitter }

    var now: Date { current.withLock { $0 } }

    func advance(_ seconds: TimeInterval) { current.withLock { $0 += seconds } }

    var sync: SyncClock { SyncClock(now: { self.now }, jitter: { self.jitter }) }
}
