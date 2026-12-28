import Foundation
import Testing

@testable import Moneta

extension TodoSyncTests {
    var otherFile: String { file + ".other" }

    func fullTodo() -> Todo {
        let url = URL(string: "https://github.com/o/r/issues/1")!
        var todo = Todo(Issue(kind: .githubIssue, id: "o/r#1", title: "Milk", state: "open", url: url), listId: "home")
        todo.notes = "Whole"
        todo.due = .at(Date(timeIntervalSince1970: 1_800_000_000))
        todo.estimateMinutes = 45
        todo.priority = .high
        todo.repeat = Repeat(rule: "FREQ=DAILY")
        return todo
    }

    func expectNothingReadable() throws {
        let stored = try text(.object(RecordServer.bodies.mapValues(JSON.object)))
        for secret in ["Milk", "Whole", "Home", "FREQ", "#6F63D9", "high", "github"] { #expect(!stored.contains(secret)) }
        for (name, body) in RecordServer.bodies where !name.hasPrefix("setting/") {
            #expect(body.filter { $0.value["locked"] == nil }.keys.allSatisfy(["listId", "orderKey", "parentId"].contains))
        }
    }

    func expectMissingKey(_ todos: Todos) async throws {
        let failure = await #expect(throws: HTTPError.self) { try await online { try await todos.sync() } }
        #expect(failure.map(Todos.isMissingKey) == true)
    }

    @Test func aLockedTodoIsUnreadableOnTheServerAndWholeOnAnotherPhone() async throws {
        let todos = try await phone(locks: true)
        let todo = fullTodo()
        try await todos.addList(name: "Home", id: "home", look: CategoryLook(tone: "#6F63D9", emoji: "🏠"))
        try await todos.add(todo)
        try await todos.saveSetting("todosByDate", "true")
        #expect(try await online { try await todos.sync() }.refused.isEmpty)
        try expectNothingReadable()
        #expect(RecordServer.bodies["setting/todosByDate"] == ["value": .string("true")])
        let code = try #require(try await todos.recoveryCode)

        let other = try await phone(LocalDatabase(), file: otherFile, locks: true)
        try await expectMissingKey(other)
        await #expect(throws: HTTPError.self) { try await online { try await other.unlock(with: TodoKey().code) } }
        try await online {
            try await other.unlock(with: " " + code.lowercased().replacing("-", with: " "))
            _ = try await other.sync()
        }
        let (lists, copies) = try await other.everything()
        let copy = try #require(copies.first)
        #expect(copy.title == "Milk" && copy.notes == "Whole" && copy.due == todo.due && copy.estimateMinutes == 45)
        #expect(copy.priority == .high && copy.repeat == todo.repeat && copy.issue?.url == todo.issue?.url)
        #expect(lists.first { $0.id == "home" }?.look?.emoji == "🏠")

        try await other.edit(todo.id) { $0.notes = nil }
        _ = try await online { try await other.sync() }
        _ = try await online { try await todos.sync() }
        let changed = try #require(try await todos.everything().todos.first)
        #expect(changed.title == "Milk" && changed.notes == "")
    }

    @Test func olderTodosAreLockedOnceAndNewerEditsWin() async throws {
        RecordServer.put("list/home", ["name": .string("Home"), "orderKey": .string("1")])
        for index in 0..<45 {
            let body: [String: JSON] = ["title": .string("Milk \(index)"), "notes": .string("Whole"), "due": .null, "listId": .string("home"), "orderKey": .string("\(index)")]
            RecordServer.put("todo/\(index)", body)
        }
        let old = try await phone()
        _ = try await online { try await old.sync() }
        let todos = try await phone(locks: true)
        try await todos.edit("7") { $0.title = "Eggs" }
        _ = try await online { try await todos.sync() }
        try expectNothingReadable()
        #expect(try await titles(todos).count == 45)
        #expect(try await todos.everything().todos.contains { $0.title == "Eggs" && $0.notes == "Whole" })

        let sent = RecordServer.patchIDs
        let again = try await phone(locks: true)
        #expect(try await !online { try await again.sync() }.changed)
        #expect(RecordServer.patchIDs == sent)
        #expect(try await titles(again).contains("Milk 44"))
    }

    @Test func aFieldMovedToAnotherTodoDoesNotOpen() async throws {
        let todos = try await phone(locks: true)
        for id in ["a", "b"] { try await todos.add(Todo(id: id, title: id)) }
        _ = try await online { try await todos.sync() }
        RecordServer.put("todo/a", RecordServer.bodies["todo/b"])
        #expect(try await !online { try await todos.sync() }.changed)
        #expect(try await titles(todos).sorted() == ["a", "b"])
    }

    @Test func startingOverForgetsTheOldTodosAndLocksNewOnes() async throws {
        let todos = try await phone(locks: true)
        try await todos.add(Todo(title: "Milk"))
        _ = try await online { try await todos.sync() }

        let other = try await phone(LocalDatabase(), file: otherFile, locks: true)
        try await other.add(Todo(title: "Never sent"))
        try await other.saveSetting("todosByDate", "true")
        try await online { try await other.startOver() }
        try await other.add(Todo(title: "Home"))
        _ = try await online { try await other.sync() }
        #expect(try await titles(other) == ["Home"])
        #expect(RecordServer.bodies["setting/todosByDate"] == ["value": .string("true")])
        try expectNothingReadable()
        await #expect(throws: HTTPError.self) { try await online { try await todos.sync() } }
        try await expectMissingKey(todos)
    }

    @Test func aRequestForOnePersonIsNotSentAsAnother() async throws {
        let backend = try await phone().backend
        await #expect(throws: CancellationError.self) {
            try await online { try await backend.request("GET", "v1/todo-key", for: "mt_other", as: JSON.self) }
        }
    }

    @Test func aPhoneWithoutTheLockCannotSendReadableTodos() async throws {
        let todos = try await phone(locks: true)
        _ = try await online { try await todos.sync() }
        let unlocked = try await phone(LocalDatabase(), file: otherFile)
        try await unlocked.add(Todo(title: "Milk"))
        try await expectMissingKey(unlocked)
        #expect(RecordServer.bodies.isEmpty)
        #expect(try await unlocked.hasUnsent)
    }

    @Test func theRecoveryCodeIsTheKeyAndLocksHideLengths() throws {
        let key = TodoKey()
        #expect(key.code.wholeMatch(of: /([0-9A-HJKMNP-TV-Z]{4}-){7}[0-9A-HJKMNP-TV-Z]{4}/) != nil)
        let same = try #require(TodoKey(code: key.code))
        #expect(same.id == key.id && same.code == key.code)
        #expect(try same.unlock(key.lock(.string("Milk"), at: "p"), at: "p") == .string("Milk"))
        #expect(TodoKey(code: "0000") == nil && TodoKey(code: key.code + "A") == nil && TodoKey(code: "U" + key.code.dropFirst()) == nil)
        let values: [JSON] = [.null, .string("Milk"), .number(1_800_000_000_000)]
        #expect(try Set(values.map { try key.lock($0, at: "p")["locked"]!.string!.count }).count == 1)
        #expect(try key.lock(.null, at: "p") != key.lock(.null, at: "p"))
    }
}
