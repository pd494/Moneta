import Foundation
import Testing

@testable import Moneta

@Suite(.serialized, .enabled(if: hasSession))
struct TodosTests {
    let moneta: Moneta
    let backend: URL
    let session: String

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        backend = try #require(environment["MONETA_BACKEND"].flatMap { URL(string: $0) })
        session = try String(contentsOfFile: #require(environment["MONETA_SESSION_FILE"]), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        moneta = Moneta(backend: backend)
        try await staleSweep.value
    }

    func changes(since start: Int = 0) async throws -> (records: [String: Object], seq: Int) {
        var records: [String: Object] = [:]
        var since = start
        var more = true
        while more {
            var query = [URLQueryItem(name: "since", value: String(since))]
            if start == 0 { query.append(URLQueryItem(name: "live", value: "1")) }
            let reply = try await request("GET", backend.appending(path: "v1/records").appending(queryItems: query), bearer: session)
            try #require(reply.status == 200)
            for record in reply.object["records"] as? [Object] ?? [] {
                records["\(record["kind"] as? String ?? "")/\(record["id"] as? String ?? "")"] = record
            }
            since = try #require(reply.object["seq"] as? Int)
            more = try #require(reply.object["more"] as? Bool)
        }
        return (records, since)
    }

    func stored() async throws -> [String: Object] {
        try await changes().records
    }

    func body(_ kind: String, _ id: String) async throws -> Object {
        try #require(try await stored()["\(kind)/\(id)"]?["body"] as? Object)
    }

    func storedOrder(in list: TodoList) async throws -> [String] {
        var members: [(id: String, orderKey: String)] = []
        for (key, record) in try await stored() where key.hasPrefix("todo/") {
            let body = try #require(record["body"] as? Object)
            if body["listId"] as? String == list.id {
                members.append((try #require(record["id"] as? String), try #require(body["orderKey"] as? String)))
            }
        }
        return members.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }.map(\.id)
    }

    func isDeleted(_ kind: String, _ id: String) async throws -> Bool {
        try await stored()["\(kind)/\(id)"] == nil
    }

    func inList(_ run: (TodoList) async throws -> Void) async throws {
        let list = try await moneta.todos.addList(name: e2eName())
        do {
            try await run(list)
        } catch {
            try? await moneta.todos.deleteList(list.id)
            throw error
        }
        try await moneta.todos.deleteList(list.id)
        #expect(try await isDeleted("list", list.id))
    }

    func capture(_ text: String, in list: TodoList) async throws -> Todo {
        let todo = try await Todo(parsing: text, lists: [list], in: .current)
        return try await moneta.todos.add(todo)
    }

    func subtodo(_ title: String, of parent: Todo) async throws -> Todo {
        var child = Todo(title: title, listId: parent.listId)
        child.parentId = parent.id
        return try await moneta.todos.add(child)
    }

    func raw(_ patch: String) async throws {
        let reply = try await request("POST", backend.appending(path: "v1/records/patches"), bearer: session, body: #"{"patches":[\#(patch)]}"#)
        try #require(reply.status == 200)
    }

    @Test func aCapturedLineIsStoredFieldByField() async throws {
        try await inList { list in
            let todo = try await capture("meeting with Sam thursday 2pm for 30m every week @\(list.name) !high", in: list)
            let stored = try await body("todo", todo.id)
            #expect(stored["title"] as? String == "meeting with Sam")
            #expect(stored["listId"] as? String == list.id)
            #expect(stored["estimateMinutes"] as? Int == 30)
            #expect(stored["priority"] as? String == "high")
            #expect(stored["repeat"] as? NSDictionary == ["kind": "schedule", "rule": "FREQ=WEEKLY"])
            let due = try #require((stored["due"] as? Object)?["at"] as? Int)
            let date = Date(timeIntervalSince1970: Double(due) / 1000)
            #expect(Calendar.current.component(.weekday, from: date) == 5)
            #expect(Calendar.current.component(.hour, from: date) == 14)
            #expect(date > .now)
            #expect(date < .now.addingTimeInterval(8 * 86400))
        }
    }

    @Test func anEditSendsOnlyTheChangedFields() async throws {
        try await inList { list in
            let added = try await capture("plan trip tomorrow 9am for 60m !low @\(list.name)", in: list)
            _ = try await moneta.todos.edit(added.id) { todo in
                try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(added.id)","set":{"notes":"from another device"}}"#)
                todo.title = "plan the trip"
                todo.priority = .high
                todo.due = nil
                todo.estimateMinutes = nil
            }

            let stored = try await body("todo", added.id)
            #expect(stored["title"] as? String == "plan the trip")
            #expect(stored["priority"] as? String == "high")
            #expect(stored["due"] is NSNull)
            #expect(stored["estimateMinutes"] is NSNull)
            #expect(stored["notes"] as? String == "from another device")
            #expect(stored["listId"] as? String == list.id)
        }
    }

    @Test func doneAndUndoneSetAndClearTheCompletionTime() async throws {
        try await inList { list in
            let added = try await capture("ship it @\(list.name)", in: list)
            let finished = try await moneta.todos.complete(added.id, in: .current)
            #expect(finished.completedAt != nil)
            let completed = try #require(try await body("todo", added.id)["completedAt"] as? Int)
            #expect(abs(Double(completed) / 1000 - Date.now.timeIntervalSince1970) < 60)
            #expect(try await moneta.todos.all(in: list.id).first?.group(in: .current) == .completed)

            _ = try await moneta.todos.edit(added.id) { $0.completedAt = nil }
            #expect(try await body("todo", added.id)["completedAt"] is NSNull)
            #expect(try await moneta.todos.all(in: list.id).first?.group(in: .current) == .noDate)
        }
    }

    @Test func reorderingChangesTheStoredOrder() async throws {
        try await inList { list in
            var ids: [String] = []
            for title in ["one", "two", "three"] {
                ids.append(try await capture("\(title) @\(list.name)", in: list).id)
            }
            try await moneta.todos.reorder(ids[2], after: nil)
            #expect(try await storedOrder(in: list) == [ids[2], ids[0], ids[1]])
            try await moneta.todos.reorder(ids[2], after: ids[0])
            #expect(try await storedOrder(in: list) == [ids[0], ids[2], ids[1]])
            #expect(try await moneta.todos.all(in: list.id).map(\.id) == [ids[0], ids[2], ids[1]])
        }
    }

    @Test func reorderingMovesATodoWithItsSubtodos() async throws {
        try await inList { list in
            let first = try await capture("first @\(list.name)", in: list)
            let parent = try await capture("parent @\(list.name)", in: list)
            let child = try await subtodo("child", of: parent)
            try await moneta.todos.reorder(parent.id, after: nil)
            #expect(try await storedOrder(in: list) == [parent.id, child.id, first.id])
            await #expect(throws: HTTPError.self) { try await moneta.todos.reorder(parent.id, after: child.id) }
        }
    }

    @Test func duplicatingCopiesTheSubtreeRightAfterTheOriginalsSubtodos() async throws {
        try await inList { list in
            let parent = try await moneta.todos.edit(try await capture("parent @\(list.name)", in: list).id) { $0.notes = "keep me" }
            let a = try await subtodo("a", of: parent)
            let b = try await subtodo("b", of: parent)
            let grandchild = try await subtodo("grandchild", of: a)
            _ = try await moneta.todos.complete(grandchild.id, in: .current)
            let last = try await capture("last @\(list.name)", in: list)
            try await moneta.todos.reorder(b.id, after: parent.id)

            let copy = try await moneta.todos.duplicate(parent.id)

            let order = try await storedOrder(in: list)
            #expect(order.count == 9)
            #expect(order.prefix(4) == [parent.id, b.id, a.id, grandchild.id])
            #expect(order[4] == copy.id)
            #expect(order.last == last.id)
            var titles: [String] = []
            for id in order[4...7] {
                titles.append(try #require(try await body("todo", id)["title"] as? String))
            }
            #expect(titles == ["parent", "b", "a", "grandchild"])
            #expect(try await body("todo", copy.id)["notes"] as? String == "keep me")
            #expect(try await body("todo", order[6])["parentId"] as? String == copy.id)
            let copiedGrandchild = try await body("todo", order[7])
            #expect(copiedGrandchild["parentId"] as? String == order[6])
            #expect(copiedGrandchild["completedAt"] == nil || copiedGrandchild["completedAt"] is NSNull)
            #expect(try await body("todo", grandchild.id)["completedAt"] is NSNumber)
        }
    }

    @Test func listsReorderAndRename() async throws {
        try await inList { first in
            try await inList { second in
                try await moneta.todos.reorderList(second.id, after: nil)
                let lists = try await moneta.todos.lists()
                let positions = lists.map(\.id)
                let second = try #require(positions.firstIndex(of: second.id))
                #expect(second < (try #require(positions.firstIndex(of: first.id))))

                let renamed = try await moneta.todos.renameList(first.id, to: "renamed \(first.name)")
                #expect(try await body("list", first.id)["name"] as? String == renamed.name)
                #expect(try await moneta.todos.list(renamed.name.uppercased()).id == first.id)
            }
        }
    }

    @Test func movingToAnotherListMovesTheSubtodosToo() async throws {
        try await inList { from in
            try await inList { to in
                let parent = try await capture("parent @\(from.name)", in: from)
                let child = try await subtodo("child", of: parent)
                let sibling = try await capture("already there @\(to.name)", in: to)

                let moved = try await moneta.todos.edit(parent.id) { $0.listId = to.id }

                #expect(try await body("todo", parent.id)["listId"] as? String == to.id)
                #expect(try await body("todo", child.id)["listId"] as? String == to.id)
                #expect(moved.orderKey == parent.orderKey)
                #expect(try await storedOrder(in: to) == [parent.id, child.id, sibling.id])
                #expect(try await moneta.todos.all(in: from.id).isEmpty)
                #expect(try await moneta.todos.all(in: to.id).count == 3)
            }
        }
    }

    @Test func deletingATodoDeletesItsSubtodos() async throws {
        try await inList { list in
            let parent = try await capture("parent @\(list.name)", in: list)
            let child = try await subtodo("child", of: parent)
            let grandchild = try await subtodo("grandchild", of: child)
            let other = try await capture("other @\(list.name)", in: list)

            try await moneta.todos.delete(parent.id)
            #expect(try await isDeleted("todo", parent.id))
            #expect(try await isDeleted("todo", child.id))
            #expect(try await isDeleted("todo", grandchild.id))
            #expect(try await moneta.todos.all(in: list.id).map(\.id) == [other.id])
        }
    }

    @Test func doneOnARepeatingTodoMovesItsDueAndOpensItsSubtodosAgain() async throws {
        try await inList { list in
            let repeating = try await capture("water plants every day @\(list.name)", in: list)
            _ = try await moneta.todos.edit(repeating.id) { $0.due = day(Calendar.current.date(byAdding: .day, value: -40, to: .now)!) }
            let child = try await subtodo("check soil", of: repeating)
            _ = try await moneta.todos.complete(child.id, in: .current)

            let done = try await moneta.todos.complete(repeating.id, in: .current)

            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
            let stored = try await body("todo", repeating.id)
            #expect((stored["due"] as? Object)?["day"] as? String == day(tomorrow).text(in: .current))
            #expect(stored["completedAt"] == nil || stored["completedAt"] is NSNull)
            #expect(done.completedAt == nil)
            #expect(try await body("todo", child.id)["completedAt"] is NSNull)

            let once = try await capture("one time @\(list.name)", in: list)
            let step = try await subtodo("step", of: once)
            _ = try await moneta.todos.complete(step.id, in: .current)
            _ = try await moneta.todos.complete(once.id, in: .current)
            #expect(try await body("todo", step.id)["completedAt"] is NSNumber)
        }
    }

    @Test func todayAlsoShowsOpenOverdueTodos() async throws {
        try await inList { list in
            let startOfToday = Calendar.current.startOfDay(for: .now)
            func add(_ title: String, _ days: Int?, done: Bool = false) async throws -> String {
                var todo = Todo(title: title, listId: list.id)
                todo.due = days.map { day(Calendar.current.date(byAdding: .day, value: $0, to: startOfToday)!) }
                if done { todo.completedAt = .now }
                return try await moneta.todos.add(todo).id
            }
            let overdue = try await add("overdue", -3)
            let today = try await add("today", 0)
            let doneToday = try await add("done today", 0, done: true)
            let doneOverdue = try await add("done overdue", -2, done: true)
            let tomorrow = try await add("tomorrow", 1)
            let undated = try await add("undated", nil)

            let shown = Set(try await moneta.todos.dueToday(in: .current).map(\.id))
            #expect(shown.intersection([overdue, today, doneToday, doneOverdue, tomorrow, undated]) == [overdue, today, doneToday])
        }
    }

    @Test func aRepeatingCaptureIsStoredWithItsFirstDueDay() async throws {
        try await inList { list in
            let rent = try await capture("pay rent every month on the 1st @\(list.name)", in: list)
            let stored = try await body("todo", rent.id)
            #expect(stored["repeat"] as? NSDictionary == ["kind": "schedule", "rule": "FREQ=MONTHLY;BYMONTHDAY=1"])
            let day = try #require((stored["due"] as? Object)?["day"] as? String)
            let date = try Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            #expect(Calendar.current.component(.day, from: date) == 1)
            #expect(date >= Calendar.current.startOfDay(for: .now))
        }
    }

    @Test func aTodoCannotBeItsOwnAncestor() async throws {
        try await inList { list in
            let top = try await capture("top @\(list.name)", in: list)
            let middle = try await subtodo("middle", of: top)
            let bottom = try await subtodo("bottom", of: middle)

            await #expect(throws: HTTPError.self) { try await moneta.todos.edit(top.id) { $0.parentId = top.id } }
            await #expect(throws: HTTPError.self) { try await moneta.todos.edit(top.id) { $0.parentId = bottom.id } }
            #expect(try await body("todo", top.id)["parentId"] == nil)
            _ = try await moneta.todos.edit(bottom.id) { $0.parentId = top.id }
            #expect(try await body("todo", bottom.id)["parentId"] as? String == top.id)
        }
    }

    @Test func aRecordThatCannotBeReadFailsWithItsKindAndId() async throws {
        try await inList { list in
            let good = try await capture("good @\(list.name)", in: list)
            let broken = "e2e-broken-\(UUID().uuidString.prefix(8))"
            try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","set":{"listId":"\#(list.id)","orderKey":"5"}}"#)
            do {
                await #expect { try await moneta.todos.all(in: list.id) } throws: { error in
                    let message = (error as? HTTPError)?.message ?? ""
                    return message.contains("todo \(broken)")
                }
                await #expect(throws: HTTPError.self) { try await moneta.todos.complete(good.id, in: .current) }
            } catch {
                try? await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","delete":true}"#)
                throw error
            }
            try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","delete":true}"#)
        }
    }

    @Test func aListIsDeletedAfterAllItsTodos() async throws {
        let list = try await moneta.todos.addList(name: e2eName())
        var ids: [String] = []
        do {
            for index in 0..<201 {
                ids.append("e2e-bulk-\(index)-\(UUID().uuidString.prefix(8))")
            }
            var patches: [String] = []
            for (index, id) in ids.enumerated() {
                patches.append(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(id)","set":{"title":"bulk","listId":"\#(list.id)","orderKey":"\#(index)"}}"#)
            }
            try await raw(patches[..<200].joined(separator: ","))
            try await raw(patches[200])
        } catch {
            try? await moneta.todos.deleteList(list.id)
            throw error
        }

        let before = try await changes().seq
        try await moneta.todos.deleteList(list.id)

        let records = try await changes(since: before).records
        let listDeletedAt = try #require(records["list/\(list.id)"]?["deletedAt"] as? Int)
        for id in ids {
            let todoDeletedAt = try #require(records["todo/\(id)"]?["deletedAt"] as? Int)
            #expect(todoDeletedAt <= listDeletedAt)
        }
    }

    @Test func todosWithoutAListLandInTheInboxAndDueTodayShowsInToday() async throws {
        let added = try await moneta.todos.add({
            var todo = Todo(title: "\(e2eName()) inbox")
            todo.due = day(Calendar.current.startOfDay(for: .now))
            return todo
        }())
        do {
            #expect(try await body("todo", added.id)["listId"] as? String == "inbox")
            #expect(try await moneta.todos.all(in: "Inbox").contains { $0.id == added.id })
            #expect(try await moneta.todos.dueToday(in: .current).contains { $0.id == added.id })
            #expect(try await moneta.todos.dueToday(in: .current).first { $0.id == added.id }?.group(in: .current) == .today)
        } catch {
            try? await moneta.todos.delete(added.id)
            throw error
        }
        try await moneta.todos.delete(added.id)
        #expect(try await isDeleted("todo", added.id))
    }

    @Test func dissolvingAListKeepsItsTodosInTheInbox() async throws {
        let list = try await moneta.todos.addList(name: e2eName(), id: Todo.newID())
        let title = e2eName()
        let todo = try await moneta.todos.add(Todo(title: title))
        do {
            #expect(try await moneta.todos.move(todo.id, to: list.id).listId == list.id)
            try await moneta.todos.dissolveList(list.id)
            #expect(try await isDeleted("list", list.id))
            let (lists, todos) = try await moneta.todos.everything()
            #expect(!lists.contains { $0.id == list.id })
            #expect(todos.first { $0.id == todo.id }?.listId == "inbox")
        } catch {
            try? await moneta.todos.delete(todo.id)
            try? await moneta.todos.deleteList(list.id)
            throw error
        }
        try await moneta.todos.delete(todo.id)
        await #expect(throws: HTTPError.self) { try await moneta.todos.dissolveList("inbox") }
    }

    @Test func badInputFailsWithoutWriting() async throws {
        await #expect(throws: HTTPError.self) { try await moneta.todos.todo("no-such-todo") }
        await #expect(throws: HTTPError.self) { try await moneta.todos.list("no-such-list") }
        await #expect(throws: HTTPError.self) { try await moneta.todos.reorder("no-such-todo", after: nil) }
        await #expect(throws: HTTPError.self) { try await moneta.todos.delete("no-such-todo") }
        await #expect(throws: HTTPError.self) { try await moneta.todos.deleteList("inbox") }
        await #expect(throws: HTTPError.self) { try await moneta.todos.reorderList("inbox", after: nil) }
        await #expect(throws: HTTPError.self) { try await moneta.todos.renameList("Inbox", to: "Mine") }
        for name in ["", "   ", " Inbox "] {
            await #expect(throws: HTTPError.self) { try await moneta.todos.addList(name: name) }
        }
        try await inList { list in
            let todo = try await capture("keep me @\(list.name)", in: list)
            await #expect(throws: HTTPError.self) { try await moneta.todos.edit(todo.id) { $0.title = "   " } }
            await #expect(throws: HTTPError.self) { try await moneta.todos.renameList(list.id, to: "inbox") }
            #expect(try await body("todo", todo.id)["title"] as? String == "keep me")
            #expect(try await body("list", list.id)["name"] as? String == list.name)
        }
        #expect(try await stored()["list/inbox"] == nil)
    }
}

private func e2eName() -> String {
    "e2e\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
}

private let staleSweep = Task {
    let moneta = Moneta(backend: URL(string: ProcessInfo.processInfo.environment["MONETA_BACKEND"]!)!)
    for list in try await moneta.todos.lists() {
        if isStale(list.name) {
            try await moneta.todos.deleteList(list.id)
            continue
        }
        for todo in try await moneta.todos.all(in: list.id) where isStale(todo.title) {
            try await moneta.todos.delete(todo.id)
        }
    }
}

private func isStale(_ name: String) -> Bool {
    guard name.hasPrefix("e2e") else { return false }
    guard let created = Int(name.dropFirst(3).prefix { $0 != "-" }) else { return false }
    return created < Int(Date.now.timeIntervalSince1970) - 3600
}
