import Foundation
import Testing

@testable import Moneta

extension TodoSyncTests {
    private func milk(_ title: String = "Milk", completed: Date? = nil) -> PhoneReminder {
        PhoneReminder(item: "ek1", list: "phone", title: title, due: .day(DateComponents(year: 2027, month: 1, day: 4)), completedAt: completed)
    }

    private func follow(_ todos: Todos, _ found: PhoneReminder...) async throws -> [PhoneReminderChange] { try await todos.follow(found, in: ["phone"]).sending }

    private func only(_ todos: Todos) async throws -> Todo {
        let all = try await todos.everything().todos
        #expect(all.count == 1)
        return try #require(all.first)
    }

    @Test func aReminderBecomesATodoThatStaysOnThePhone() async throws {
        let todos = try await phone()
        #expect(try await follow(todos, milk()).isEmpty)
        let todo = try await only(todos)
        #expect(todo.title == "Milk" && todo.listId == Todo.reminders && todo.due != nil)
        try await todos.edit(todo.id) { $0.estimateMinutes = 45 }
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.patchIDs.isEmpty)
        let again = try await todos.follow([milk()], in: ["phone"])
        #expect(!again.changed && again.sending.isEmpty)
        #expect(try await only(todos).estimateMinutes == 45)
    }

    @Test func changesGoBothWaysAndTheOnesMadeHereWin() async throws {
        let todos = try await phone()
        _ = try await follow(todos, milk())
        let id = try await only(todos).id
        try await todos.edit(id) { $0.title = "Oat milk" }
        var theirs = milk("Soy milk")
        theirs.notes = "Two"
        let sent = try #require(try await follow(todos, theirs).first)
        #expect(sent.new?.title == "Oat milk" && sent.new?.notes == "Two" && sent.new?.item == "ek1")
        try await todos.link(id, to: sent.new)
        #expect(try await follow(todos, try #require(sent.new)).isEmpty)
        #expect(try await only(todos).notes == "Two")
        #expect(try await follow(todos, theirs).isEmpty)
        #expect(try await only(todos).title == "Soy milk")
    }

    @Test func aTodoAddedToRemindersIsSentOnce() async throws {
        let todos = try await phone()
        let todo = try await todos.add(Todo(title: "Milk", listId: Todo.reminders))
        let sent = try #require(try await follow(todos).first)
        #expect(sent.old == nil && sent.todo == todo.id)
        let saved = PhoneReminder(item: "ek2", list: "phone", title: "Milk")
        try await todos.link(todo.id, to: saved)
        #expect(try await follow(todos, saved).isEmpty)
        #expect(try await only(todos).id == todo.id)
    }

    @Test func deletingGoesBothWays() async throws {
        let todos = try await phone()
        _ = try await follow(todos, milk())
        let first = try await only(todos)
        var step = Todo(title: "Step", listId: Todo.reminders)
        step.parentId = first.id
        try await todos.add(step)
        #expect(try await follow(todos, milk()).isEmpty)
        #expect(try await follow(todos).isEmpty)
        #expect(try await todos.everything().todos.isEmpty)
        #expect(try await follow(todos).isEmpty)

        _ = try await follow(todos, milk())
        let second = try await only(todos).id
        try await todos.delete(second)
        let sent = try #require(try await follow(todos, milk()).first)
        #expect(sent.new == nil && sent.old?.item == "ek1" && sent.todo == second)
        try await todos.link(second, to: nil)
        #expect(try await follow(todos).isEmpty)
        #expect(try await todos.everything().todos.isEmpty)
    }

    @Test func finishingGoesBothWays() async throws {
        let todos = try await phone()
        _ = try await follow(todos, milk())
        let todo = try await only(todos)
        try await todos.complete(todo.id, in: newYork)
        #expect(try await follow(todos, milk()).first?.new?.completedAt != nil)
        try await todos.link(todo.id, to: milk(completed: .now))
        #expect(try await follow(todos, milk()).isEmpty)
        #expect(try await only(todos).completedAt == nil)
    }

    @Test func aTodoKeepsItsIDOnTheWayToRemindersAndBack() async throws {
        let todos = try await phone()
        let todo = try await todos.add(Todo(title: "Milk"))
        _ = try await online { try await todos.sync() }
        try await todos.move(todo.id, to: Todo.reminders)
        try await todos.edit(todo.id) { $0.title = "Secret" }
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies["todo/" + todo.id]?["listId"] == .string(Todo.reminders))
        #expect(RecordServer.bodies["todo/" + todo.id]?["title"] == .string("Milk"))
        #expect(try await only(todos).title == "Secret")
        try await todos.move(todo.id, to: Todo.inbox)
        try await todos.backend.store("mt_user")
        _ = try await online { try await todos.sync() }
        #expect(RecordServer.bodies["todo/" + todo.id]?["title"] == .string("Secret"))
        #expect(RecordServer.bodies["todo/" + todo.id]?["listId"] == .string(Todo.inbox))
        #expect(try await only(todos).listId == Todo.inbox)
    }

    @Test func startingOverOnTheServerKeepsReminders() async throws {
        let todos = try await phone()
        _ = try await follow(todos, milk())
        _ = try await online { try await todos.sync() }
        #expect(try await only(todos).title == "Milk")
        try todos.clear()
        #expect(try await todos.everything().todos.isEmpty)
        #expect(try await follow(todos, milk()).isEmpty)
        #expect(try await only(todos).title == "Milk")
    }

    @Test func aMissingAccountOrANewIdentifierKeepsTheTodo() async throws {
        let todos = try await phone()
        _ = try await follow(todos, milk())
        let id = try await only(todos).id
        #expect(try await todos.follow([], in: []).sending.isEmpty)
        #expect(try await only(todos).id == id)
        var renumbered = milk()
        renumbered.item = "ek9"
        #expect(try await follow(todos, renumbered).isEmpty)
        #expect(try await only(todos).id == id)
        #expect(try await !todos.follow([renumbered], in: ["phone"]).changed)
    }

    @Test(arguments: [("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", "2027-02-26"), ("FREQ=MONTHLY;BYDAY=SA,SU;BYSETPOS=1", "2027-02-06"), ("FREQ=MONTHLY;BYMONTHDAY=1,15", "2027-02-01")])
    func remindersRepeatOnTheRightDay(rule: String, next: String) throws {
        let due = Due.day(DateComponents(year: 2027, month: 1, day: 29)), now = try #require(due.date(in: newYork))
        #expect(try Repeat(rule: rule).next(after: due, in: newYork, now: now).text(in: newYork) == next)
    }

    @Test func aRepeatEndsAfterItsLastDay() async throws {
        let todos = try await phone()
        var daily = milk()
        (daily.due, daily.repeat) = (.day(DateComponents(year: 2020, month: 1, day: 4)), Repeat(rule: "FREQ=DAILY;UNTIL=20200105T235959Z"))
        _ = try await follow(todos, daily)
        #expect(try await todos.complete(try await only(todos).id, in: newYork).completedAt != nil)
    }
}
