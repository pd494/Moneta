import Foundation
@testable import MonetaCore
import Testing

struct EventImportTests {
    private func draft(id: EventID?) throws -> EventDraft {
        var draft = try Harness.draft()
        draft.id = id
        return draft
    }

    @Test func `a draft with an id creates the event under that id`() async throws {
        let harness = try await Harness()
        let id = EventID.generate()

        let created = try await harness.create(draft(id: id))

        #expect(created == id)
        #expect(harness.fake.event(id)?.title == "Demo")
    }

    @Test func `creating an id that is already in use is rejected and adds nothing`() async throws {
        let harness = try await Harness()
        let id = try await harness.create(draft(id: EventID.generate()))

        await #expect(throws: MonetaError.eventAlreadyExists(id)) {
            try await harness.moneta.send(.event(.create(draft(id: id))))
        }

        #expect(try await harness.agenda().map(\.id) == [.event(id)])
        #expect(try await harness.outbox().isEmpty)
    }

    @Test func `an id that was deleted can be created again`() async throws {
        let harness = try await Harness()
        let id = try await harness.create(draft(id: EventID.generate()))
        try await harness.moneta.send(.event(.delete(.event(id))))

        let recreated = try await harness.create(draft(id: id))

        #expect(recreated == id)
        #expect(try await harness.agenda().map(\.id) == [.event(id)])
    }
}
