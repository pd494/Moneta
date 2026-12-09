import Foundation
@testable import MonetaCore
import Testing

struct FakeCalendarProviderTests {
    @Test func `changes after a cursor hold only newer writes, and an expired cursor answers 410`() async throws {
        let fake = try FakeCalendarProvider(file: nil)
        let first = Event(id: EventID.generate(), calendar: Harness.primary, title: "First", time: try Harness.draft().time)
        let second = Event(id: EventID.generate(), calendar: Harness.primary, title: "Second", time: first.time)
        _ = try await fake.perform(.insert(first, notify: .none))

        let initial = try await fake.changes(in: Harness.primary, after: nil)
        #expect(initial.isFullResync)
        #expect(initial.changes == [.upsert(first, remoteID: first.id.rawValue)])

        _ = try await fake.perform(.insert(second, notify: .none))
        _ = try await fake.perform(.delete(first.address, notify: .none))
        let next = try await fake.changes(in: Harness.primary, after: initial.cursor)
        #expect(!next.isFullResync)
        #expect(next.changes == [.upsert(second, remoteID: second.id.rawValue), .removal(first.id)])

        fake.expireCursors()
        await #expect(throws: ProviderError.cursorExpired) {
            try await fake.changes(in: Harness.primary, after: initial.cursor)
        }
    }

    @Test func `the fake keeps its events in its file`() async throws {
        let file = URL.temporaryDirectory.appending(path: "fake-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let event = Event(id: EventID.generate(), calendar: Harness.primary, title: "Kept", time: try Harness.draft().time)
        _ = try await FakeCalendarProvider(file: file).perform(.insert(event, notify: .none))

        #expect(try FakeCalendarProvider(file: file).event(event.id) == event)
    }
}
