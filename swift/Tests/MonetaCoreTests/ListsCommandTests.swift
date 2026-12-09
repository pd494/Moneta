import Foundation
@testable import MonetaCore
import Testing

struct ListsCommandTests {
    @Test func `the inbox exists before any list is created`() async throws {
        let harness = try await Harness()

        #expect(try await harness.lists() == [TodoList.inbox])
        #expect(try await harness.backendRecords().isEmpty)
    }

    @Test func `lists are created at the end, renamed and moved`() async throws {
        let harness = try await Harness()
        let work = try await harness.addList("Work")
        let home = try await harness.addList("Home")
        #expect(try await harness.lists().map(\.name) == ["Inbox", "Work", "Home"])

        try await harness.moneta.send(.list(.move(home, .before(work))))
        try await harness.moneta.send(.list(.rename(work, to: "Office")))
        try await harness.moneta.send(.list(.move(.inbox, .last)))

        #expect(try await harness.lists().map(\.name) == ["Home", "Office", "Inbox"])
        #expect(try await harness.backendRecords().first { $0.key == .list(work) }?.body["name"] == .string("Office"))
    }

    @Test func `deleting a list hides it and its todos, and undo brings both back`() async throws {
        let harness = try await Harness()
        let errands = try await harness.addList("Errands")
        try await harness.addTodo("Post office", in: errands)
        try await harness.addTodo("Inbox item")

        let receipt = try await harness.moneta.send(.list(.delete(errands)))
        #expect(try await harness.lists().map(\.name) == ["Inbox"])
        #expect(try await harness.titles() == ["Inbox item"])

        try await harness.moneta.send(.undo(receipt.id))
        #expect(try await harness.lists().map(\.name) == ["Inbox", "Errands"])
        #expect(try await harness.titles(.list(errands)) == ["Post office"])
    }

    @Test func `the inbox cannot be deleted`() async throws {
        let harness = try await Harness()

        await #expect(throws: MonetaError.inboxIsFixed) { try await harness.moneta.send(.list(.delete(.inbox))) }
    }
}
