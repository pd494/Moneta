import Foundation
@testable import MonetaCore
import Testing

struct TodosCommandTests {
    @Test func `a new todo goes to the bottom of the inbox and reaches the backend`() async throws {
        let harness = try await Harness()
        var draft = TodoDraft(title: "Write report")
        draft.due = .day(CivilDate("2026-12-11")!)
        draft.estimate = .seconds(45 * 60)
        let receipt = try await harness.moneta.send(.todo(.create(draft)))
        try await harness.addTodo("Buy milk")

        #expect(try await harness.titles() == ["Write report", "Buy milk"])
        let id = try #require(receipt.created.lazy.compactMap { if case .todo(let id) = $0 { id } else { nil } }.first)
        let item = try await harness.todo(id)
        #expect(item.todo.list == .inbox && item.sync == .synced && receipt.canUndo)
        let body = try #require(try await harness.backendBody(of: id))
        #expect(body["title"] == .string("Write report"))
        #expect(body["listId"] == .string("inbox"))
        #expect(body["due"] == .object(["day": .string("2026-12-11")]))
        #expect(body["estimateMinutes"] == .number(45))
    }

    @Test func `edit, done and undone send only the fields they change`() async throws {
        let harness = try await Harness()
        let id = try await harness.addTodo("Draft")
        try await harness.moneta.send(.todo(.edit(id) { $0.notes = "first pass" }))
        let before = try await harness.backendRecords().map(\.seq).max()

        try await harness.moneta.send(.todo(.edit(id) { $0.title = "Final" }))
        try await harness.moneta.send(.todo(.complete(id)))
        #expect(try await harness.todo(id).todo.completedAt == harness.clock.now)
        #expect(try await harness.titles(TodoFilter()) == [])
        #expect(try await harness.titles(TodoFilter(status: .done)) == ["Final"])

        try await harness.moneta.send(.todo(.reopen(id)))
        let body = try #require(try await harness.backendBody(of: id))
        #expect(body["title"] == .string("Final") && body["notes"] == .string("first pass") && body["completedAt"] == .null)
        #expect(try await harness.backendRecords().map(\.seq).max() == before.map { $0 + 3 })
    }

    @Test func `undo of an edit restores the fields it changed`() async throws {
        let harness = try await Harness()
        let id = try await harness.addTodo("Plan trip")
        let receipt = try await harness.moneta.send(.todo(.edit(id) { $0.title = "Plan holiday" }))

        try await harness.moneta.send(.undo(receipt.id))

        #expect(try await harness.todo(id).todo.title == "Plan trip")
        await #expect(throws: MonetaError.receiptNotFound(receipt.id)) { try await harness.moneta.send(.undo(receipt.id)) }
    }

    @Test func `delete removes a todo and undo brings it back with its fields`() async throws {
        let harness = try await Harness()
        let id = try await harness.addTodo("Call bank")
        try await harness.moneta.send(.todo(.edit(id) { $0.notes = "ask about fees" }))
        let receipt = try await harness.moneta.send(.todo(.delete(id)))
        #expect(try await harness.todos().isEmpty)
        #expect(try await harness.backendBody(of: id) == [:])

        try await harness.moneta.send(.undo(receipt.id))

        let restored = try #require(try await harness.todos().first)
        #expect(restored.todo.title == "Call bank" && restored.todo.notes == "ask about fees" && restored.sync == .synced)
    }

    @Test func `move places a todo at the top, the bottom, and before or after a neighbor`() async throws {
        let harness = try await Harness()
        let a = try await harness.addTodo("A")
        let b = try await harness.addTodo("B")
        let c = try await harness.addTodo("C")

        try await harness.moneta.send(.todo(.move(c, .top(of: .inbox))))
        #expect(try await harness.titles() == ["C", "A", "B"])
        try await harness.moneta.send(.todo(.move(c, .after(a))))
        #expect(try await harness.titles() == ["A", "C", "B"])
        try await harness.moneta.send(.todo(.move(a, .bottom(of: .inbox))))
        #expect(try await harness.titles() == ["C", "B", "A"])
        try await harness.moneta.send(.todo(.move(b, .before(c))))
        #expect(try await harness.titles() == ["B", "C", "A"])
        let other = try await harness.otherDevice()
        try await other.syncNow()
        #expect(try await harness.titles(on: other) == ["B", "C", "A"])
    }

    @Test func `a todo moves into another list`() async throws {
        let harness = try await Harness()
        let work = try await harness.addList("Work")
        let id = try await harness.addTodo("Review PR")

        try await harness.moneta.send(.todo(.move(id, .top(of: work))))

        #expect(try await harness.titles(.list(work)) == ["Review PR"])
        #expect(try await harness.titles(.list(.inbox)) == [])
        #expect(try await harness.backendBody(of: id)?["listId"] == .string(work.rawValue))
    }

    @Test func `invalid todos are rejected before they reach the outbox`() async throws {
        let harness = try await Harness()
        let id = try await harness.addTodo("Stretch")

        await #expect(throws: MonetaError.invalidTodo(.emptyTitle)) { try await harness.addTodo("  ") }
        await #expect(throws: MonetaError.invalidTodo(.estimateOutOfRange(minutes: 1441))) {
            try await harness.moneta.send(.todo(.edit(id) { $0.estimate = .seconds(1441 * 60) }))
        }
        await #expect(throws: MonetaError.listNotFound(TodoListID("nowhere")!)) {
            try await harness.addTodo("Lost", in: TodoListID("nowhere")!)
        }
        await #expect(throws: MonetaError.todoNotFound(TodoID("missing")!)) { try await harness.moneta.send(.todo(.complete(TodoID("missing")!))) }
        #expect(try await harness.outbox().isEmpty)
    }
}
