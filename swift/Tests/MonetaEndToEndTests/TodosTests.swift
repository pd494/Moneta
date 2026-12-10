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
        let list = try await moneta.addTodoList(name: e2eName())
        do {
            try await run(list)
        } catch {
            try? await moneta.deleteTodoList(list.id)
            throw error
        }
        try await moneta.deleteTodoList(list.id)
        #expect(try await isDeleted("list", list.id))
    }

    func capture(_ text: String, in list: TodoList) async throws -> Todo {
        let todo = try Todo(parsing: text, lists: [list])
        return try await moneta.addTodo(todo)
    }

    func subtodo(_ title: String, of parent: Todo) async throws -> Todo {
        var child = Todo(title: title, listId: parent.listId)
        child.parentId = parent.id
        return try await moneta.addTodo(child)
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

    @Test func aDateWithoutATimeIsStoredAsACivilDay() async throws {
        try await inList { list in
            let todo = try await capture("write report friday @\(list.name)", in: list)
            let day = try #require((try await body("todo", todo.id)["due"] as? Object)?["day"] as? String)
            let date = try Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            #expect(Calendar.current.component(.weekday, from: date) == 6)
            #expect(date > Calendar.current.startOfDay(for: .now).addingTimeInterval(-86400))
        }
    }

    @Test func unicodeAndLongTextRoundTrip() async throws {
        try await inList { list in
            var todo = Todo(title: "🎉 ünïcode 日本語 \(String(repeating: "é", count: 400))", listId: list.id)
            todo.notes = String(repeating: "📝", count: 5000)
            let added = try await moneta.addTodo(todo)
            let stored = try await body("todo", added.id)
            #expect(stored["title"] as? String == todo.title)
            #expect(stored["notes"] as? String == todo.notes)
            let back = try await moneta.todo(added.id)
            #expect(back.title == todo.title)
            #expect(back.notes == todo.notes)
        }
    }

    @Test func theBackendRejectsWhatItsSchemaForbids() async throws {
        try await inList { list async throws in
            var tooLong = Todo(title: String(repeating: "x", count: 501), listId: list.id)
            await #expect(throws: HTTPError.self) { try await moneta.addTodo(tooLong) }
            tooLong.title = "ok"
            tooLong.estimateMinutes = 0
            do {
                _ = try await moneta.addTodo(tooLong)
                Issue.record("a zero estimate was accepted")
            } catch {
                #expect((error as? HTTPError)?.status == 400)
            }
            #expect(try await moneta.todos(in: list.id).isEmpty)
        }
    }

    @Test func anEditSendsOnlyTheChangedFields() async throws {
        try await inList { list in
            let added = try await capture("plan trip tomorrow 9am for 60m !low @\(list.name)", in: list)
            _ = try await moneta.editTodo(added.id) { todo in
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
            let finished = try await moneta.completeTodo(added.id)
            #expect(finished.completedAt != nil)
            let completed = try #require(try await body("todo", added.id)["completedAt"] as? Int)
            #expect(abs(Double(completed) / 1000 - Date.now.timeIntervalSince1970) < 60)
            #expect(try await moneta.todos(in: list.id).first?.group() == .completed)

            _ = try await moneta.editTodo(added.id) { $0.completedAt = nil }
            #expect(try await body("todo", added.id)["completedAt"] is NSNull)
            #expect(try await moneta.todos(in: list.id).first?.group() == .noDate)
        }
    }

    @Test func reorderingChangesTheStoredOrder() async throws {
        try await inList { list in
            var ids: [String] = []
            for title in ["one", "two", "three"] {
                ids.append(try await capture("\(title) @\(list.name)", in: list).id)
            }
            #expect(try await moneta.todos(in: list.id).map(\.id) == ids)

            try await moneta.reorderTodo(ids[2], after: nil)
            #expect(try await moneta.todos(in: list.id).map(\.id) == [ids[2], ids[0], ids[1]])
            try await moneta.reorderTodo(ids[2], after: ids[0])
            #expect(try await moneta.todos(in: list.id).map(\.id) == [ids[0], ids[2], ids[1]])

            var keys: [String] = []
            for id in [ids[0], ids[2], ids[1]] {
                keys.append(try #require(try await body("todo", id)["orderKey"] as? String))
            }
            #expect(keys == keys.sorted())
        }
    }

    @Test func listsReorderAndRename() async throws {
        try await inList { first in
            try await inList { second in
                try await moneta.reorderTodoList(second.id, after: nil)
                let lists = try await moneta.todoLists()
                let positions = lists.map(\.id)
                let second = try #require(positions.firstIndex(of: second.id))
                #expect(second < (try #require(positions.firstIndex(of: first.id))))

                let renamed = try await moneta.renameTodoList(first.id, to: "renamed \(first.name)")
                #expect(try await body("list", first.id)["name"] as? String == renamed.name)
                #expect(try await moneta.todoList(renamed.name.uppercased()).id == first.id)
            }
        }
    }

    @Test func movingToAnotherListMovesTheSubtodosToo() async throws {
        try await inList { from in
            try await inList { to in
                let parent = try await capture("parent @\(from.name)", in: from)
                let child = try await subtodo("child", of: parent)
                let sibling = try await capture("already there @\(to.name)", in: to)

                let moved = try await moneta.editTodo(parent.id) { $0.listId = to.id }

                #expect(try await body("todo", parent.id)["listId"] as? String == to.id)
                #expect(try await body("todo", child.id)["listId"] as? String == to.id)
                #expect(moved.orderKey > sibling.orderKey)
                #expect(try await moneta.todos(in: from.id).isEmpty)
                #expect(try await moneta.todos(in: to.id).count == 3)
            }
        }
    }

    @Test func deletingATodoDeletesItsSubtodos() async throws {
        try await inList { list in
            let parent = try await capture("parent @\(list.name)", in: list)
            let child = try await subtodo("child", of: parent)
            let grandchild = try await subtodo("grandchild", of: child)
            let other = try await capture("other @\(list.name)", in: list)

            try await moneta.deleteTodo(parent.id)
            #expect(try await isDeleted("todo", parent.id))
            #expect(try await isDeleted("todo", child.id))
            #expect(try await isDeleted("todo", grandchild.id))
            #expect(try await moneta.todos(in: list.id).map(\.id) == [other.id])
        }
    }

    @Test func duplicatingPlacesTheCopyRightAfterTheOriginal() async throws {
        try await inList { list in
            let first = try await moneta.editTodo(try await capture("first @\(list.name)", in: list).id) {
                $0.completedAt = .now
                $0.notes = "keep me"
            }
            _ = try await capture("second @\(list.name)", in: list)

            let copy = try await moneta.duplicateTodo(first.id)
            #expect(copy.id != first.id)
            let stored = try await body("todo", copy.id)
            #expect(stored["title"] as? String == "first")
            #expect(stored["notes"] as? String == "keep me")
            #expect(stored["completedAt"] == nil || stored["completedAt"] is NSNull)
            #expect(try await moneta.todos(in: list.id).map(\.title) == ["first", "first", "second"])
            #expect(try await moneta.todos(in: list.id)[1].id == copy.id)
        }
    }

    @Test func duplicatingCopiesEverySubtodoWithNewIDs() async throws {
        try await inList { list in
            let parent = try await capture("parent @\(list.name)", in: list)
            let child = try await subtodo("child", of: parent)
            let grandchild = try await subtodo("grandchild", of: child)
            _ = try await moneta.completeTodo(grandchild.id)

            let copy = try await moneta.duplicateTodo(parent.id)

            let order = try await storedOrder(in: list)
            #expect(order.count == 6)
            var copies: [String: Object] = [:]
            for id in order where ![parent.id, child.id, grandchild.id].contains(id) {
                let body = try await body("todo", id)
                copies[try #require(body["title"] as? String)] = body.merging(["id": id]) { $1 }
            }
            #expect(Set(copies.keys) == ["parent", "child", "grandchild"])
            #expect(copies["parent"]?["id"] as? String == copy.id)
            #expect(copies["child"]?["parentId"] as? String == copy.id)
            #expect(copies["grandchild"]?["parentId"] as? String == copies["child"]?["id"] as? String)
            #expect(copies["grandchild"]?["completedAt"] is NSNull || copies["grandchild"]?["completedAt"] == nil)
            #expect(try await body("todo", child.id)["parentId"] as? String == parent.id)
            #expect(try await body("todo", grandchild.id)["parentId"] as? String == child.id)
        }
    }

    @Test func duplicatingKeepsTheSubtodoOrder() async throws {
        try await inList { list in
            let parent = try await capture("parent @\(list.name)", in: list)
            let a = try await subtodo("a", of: parent)
            let b = try await subtodo("b", of: parent)
            let c = try await subtodo("c", of: parent)
            try await moneta.reorderTodo(c.id, after: parent.id)
            try await moneta.reorderTodo(a.id, after: b.id)

            let copy = try await moneta.duplicateTodo(parent.id)

            var titles: [String] = []
            for id in try await storedOrder(in: list) where ![parent.id, a.id, b.id, c.id].contains(id) {
                titles.append(try #require(try await body("todo", id)["title"] as? String))
            }
            #expect(titles == ["parent", "c", "b", "a"])
            #expect(try await body("todo", copy.id)["title"] as? String == "parent")
        }
    }

    @Test func doneOnARepeatingTodoMovesItsDueAndKeepsItOpen() async throws {
        try await inList { list in
            let todo = try await capture("water plants every day @\(list.name)", in: list)
            _ = try await moneta.editTodo(todo.id) { $0.due = .day(Calendar.current.date(byAdding: .day, value: -40, to: .now)!) }

            let done = try await moneta.completeTodo(todo.id)

            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now))!
            let stored = try await body("todo", todo.id)
            #expect((stored["due"] as? Object)?["day"] as? String == Due.day(tomorrow).text)
            #expect(stored["completedAt"] == nil || stored["completedAt"] is NSNull)
            #expect(done.completedAt == nil)
            #expect(try await moneta.todos(in: list.id).first?.group() == .later)
        }
    }

    @Test func aListNeedsAName() async throws {
        for name in ["", "   ", "inbox", "INBOX", " Inbox "] {
            await #expect(throws: HTTPError.self) { try await moneta.addTodoList(name: name) }
        }
        var names: [String] = []
        for (key, record) in try await stored() where key.hasPrefix("list/") {
            names.append(((record["body"] as? Object)?["name"] as? String ?? "").trimmingCharacters(in: .whitespaces).lowercased())
        }
        #expect(!names.contains("") && !names.contains("inbox"))
        try await inList { list async throws in
            await #expect(throws: HTTPError.self) { try await moneta.renameTodoList(list.id, to: "Inbox") }
            await #expect(throws: HTTPError.self) { try await moneta.renameTodoList(list.id, to: " ") }
            #expect(try await body("list", list.id)["name"] as? String == list.name)
        }
    }

    @Test func duplicatedSubtodosStayRightAfterTheirCopiedParent() async throws {
        try await inList { list in
            let parent = try await capture("parent @\(list.name)", in: list)
            let child = try await subtodo("child", of: parent)
            let grandchild = try await subtodo("grandchild", of: child)
            _ = try await capture("last @\(list.name)", in: list)

            let first = try await moneta.duplicateTodo(parent.id)
            let second = try await moneta.duplicateTodo(parent.id)

            let order = try await storedOrder(in: list)
            #expect(order.count == 10)
            #expect(order[0] == parent.id)
            #expect(order.suffix(3) == [child.id, grandchild.id, order[9]])
            var keys: [String] = []
            var titles: [[String]] = []
            for group in [Array(order[1...3]), Array(order[4...6])] {
                var names: [String] = []
                for id in group {
                    let stored = try await body("todo", id)
                    names.append(try #require(stored["title"] as? String))
                    keys.append(try #require(stored["orderKey"] as? String))
                }
                titles.append(names)
            }
            #expect(titles == [["parent", "child", "grandchild"], ["parent", "child", "grandchild"]])
            #expect(order[1] == second.id)
            #expect(order[4] == first.id)
            #expect(Set(keys).count == 6)
            #expect(try await body("todo", order[2])["parentId"] as? String == second.id)
            #expect(try await body("todo", order[5])["parentId"] as? String == first.id)
        }
    }

    @Test func doneOnARepeatingTodoOpensItsSubtodosAgain() async throws {
        try await inList { list in
            let repeating = try await capture("water plants every day @\(list.name)", in: list)
            let child = try await subtodo("check soil", of: repeating)
            let grandchild = try await subtodo("add water", of: child)
            _ = try await moneta.completeTodo(grandchild.id)
            _ = try await moneta.completeTodo(child.id)
            #expect(try await body("todo", child.id)["completedAt"] is NSNumber)

            _ = try await moneta.completeTodo(repeating.id)

            for id in [repeating.id, child.id, grandchild.id] {
                let stored = try await body("todo", id)
                #expect(stored["completedAt"] == nil || stored["completedAt"] is NSNull)
            }

            let once = try await capture("one time @\(list.name)", in: list)
            let step = try await subtodo("step", of: once)
            _ = try await moneta.completeTodo(step.id)
            _ = try await moneta.completeTodo(once.id)
            #expect(try await body("todo", once.id)["completedAt"] is NSNumber)
            #expect(try await body("todo", step.id)["completedAt"] is NSNumber)
        }
    }

    @Test func todayAlsoShowsOpenOverdueTodos() async throws {
        try await inList { list in
            let startOfToday = Calendar.current.startOfDay(for: .now)
            func add(_ title: String, _ days: Int?, done: Bool = false) async throws -> String {
                var todo = Todo(title: title, listId: list.id)
                todo.due = days.map { .day(Calendar.current.date(byAdding: .day, value: $0, to: startOfToday)!) }
                if done { todo.completedAt = .now }
                return try await moneta.addTodo(todo).id
            }
            let overdue = try await add("overdue", -3)
            let yesterday = try await add("yesterday", -1)
            let today = try await add("today", 0)
            let doneToday = try await add("done today", 0, done: true)
            let doneOverdue = try await add("done overdue", -2, done: true)
            let tomorrow = try await add("tomorrow", 1)
            let undated = try await add("undated", nil)

            var expected: Set<String> = []
            for id in [overdue, yesterday, today, doneToday, doneOverdue, tomorrow, undated] {
                let stored = try await body("todo", id)
                let day = (stored["due"] as? Object)?["day"] as? String
                let open = stored["completedAt"] == nil || stored["completedAt"] is NSNull
                let date = try day.map { try Date($0, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
                if let date, date <= startOfToday, open || date == startOfToday { expected.insert(id) }
            }
            #expect(expected == [overdue, yesterday, today, doneToday])

            let shown = try await moneta.todos(in: nil).map(\.id)
            #expect(Set(shown).intersection([overdue, yesterday, today, doneToday, doneOverdue, tomorrow, undated]) == expected)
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

            let trash = try await capture("trash every other week @\(list.name)", in: list)
            #expect(try await body("todo", trash.id)["repeat"] as? NSDictionary == ["kind": "schedule", "rule": "FREQ=WEEKLY;INTERVAL=2"])

            let conference = try await capture("conf friday 9am to saturday 5pm @\(list.name)", in: list)
            let stored2 = try await body("todo", conference.id)
            #expect(stored2["estimateMinutes"] == nil || stored2["estimateMinutes"] is NSNull)
            #expect((stored2["due"] as? Object)?["at"] is Int)
        }
    }

    @Test func tiedOrderKeysStillReorderRightAfter() async throws {
        try await inList { list in
            var ids: [String] = []
            for title in ["one", "two", "three", "four"] {
                ids.append(try await capture("\(title) @\(list.name)", in: list).id)
            }
            for id in ids {
                try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(id)","set":{"orderKey":"4611686018427387904"}}"#)
            }
            let tied = try await storedOrder(in: list)
            #expect(tied == ids.sorted())

            try await moneta.reorderTodo(tied[3], after: tied[0])

            #expect(try await storedOrder(in: list) == [tied[0], tied[3], tied[1], tied[2]])
            #expect(try await moneta.todos(in: list.id).map(\.id) == [tied[0], tied[3], tied[1], tied[2]])
        }
    }

    @Test func aTodoCannotBeItsOwnAncestor() async throws {
        try await inList { list in
            let top = try await capture("top @\(list.name)", in: list)
            let middle = try await subtodo("middle", of: top)
            let bottom = try await subtodo("bottom", of: middle)

            await #expect(throws: HTTPError.self) { try await moneta.editTodo(top.id) { $0.parentId = top.id } }
            await #expect(throws: HTTPError.self) { try await moneta.editTodo(top.id) { $0.parentId = bottom.id } }
            await #expect(throws: HTTPError.self) { try await moneta.editTodo(middle.id) { $0.parentId = bottom.id } }

            #expect(try await body("todo", top.id)["parentId"] == nil)
            #expect(try await body("todo", middle.id)["parentId"] as? String == top.id)
            _ = try await moneta.editTodo(bottom.id) { $0.parentId = top.id }
            #expect(try await body("todo", bottom.id)["parentId"] as? String == top.id)
        }
    }

    @Test func aTodoKeepsItsTitle() async throws {
        try await inList { list in
            let todo = try await capture("keep me @\(list.name)", in: list)
            await #expect(throws: HTTPError.self) { try await moneta.editTodo(todo.id) { $0.title = "" } }
            await #expect(throws: HTTPError.self) { try await moneta.editTodo(todo.id) { $0.title = "   " } }
            #expect(try await body("todo", todo.id)["title"] as? String == "keep me")
        }
    }

    @Test func aListNamedTodayIsNotHiddenByTheTodayView() async throws {
        let list = try await moneta.addTodoList(name: "today")
        var inbox = Todo(title: "\(e2eName()) due today")
        inbox.due = .day(Calendar.current.startOfDay(for: .now))
        let due = try await moneta.addTodo(inbox)
        do {
            let inside = try await moneta.addTodo(Todo(title: "\(e2eName()) inside today", listId: list.id))
            #expect(try await moneta.todos(in: "today").map(\.id) == [inside.id])
            #expect(try await moneta.todos(in: nil).contains { $0.id == due.id })
            #expect(try await moneta.todos(in: nil).contains { $0.id == inside.id } == false)
        } catch {
            try? await moneta.deleteTodo(due.id)
            try? await moneta.deleteTodoList(list.id)
            throw error
        }
        try await moneta.deleteTodo(due.id)
        try await moneta.deleteTodoList(list.id)
        #expect(try await isDeleted("todo", due.id))
        #expect(try await isDeleted("list", list.id))
    }

    @Test func deletingAListDeletesItsTodos() async throws {
        let list = try await moneta.addTodoList(name: e2eName())
        let todo = try await capture("doomed @\(list.name)", in: list)
        try await moneta.deleteTodoList(list.id)
        #expect(try await isDeleted("list", list.id))
        #expect(try await isDeleted("todo", todo.id))
        #expect(try await moneta.todoLists().contains { $0.id == list.id } == false)
    }

    @Test func doneOnARepeatingTodoUsesTheZoneTheCLISets() async throws {
        let zone = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        let previous = NSTimeZone.default
        NSTimeZone.default = zone
        defer { NSTimeZone.default = previous }
        let calendar = Calendar.gregorian(zone)
        try await inList { list in
            var todo = Todo(title: "zoned", listId: list.id)
            todo.due = .at(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 23, minute: 30))!)
            todo.repeat = try Repeat(rule: "FREQ=DAILY")
            let added = try await moneta.addTodo(todo)

            _ = try await moneta.completeTodo(added.id)

            let at = try #require((try await body("todo", added.id)["due"] as? Object)?["at"] as? Int)
            let due = Date(timeIntervalSince1970: Double(at) / 1000)
            #expect(calendar.dateComponents([.hour, .minute], from: due) == DateComponents(hour: 23, minute: 30))
            #expect(calendar.isDate(due, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: .now)!))
        }
    }

    @Test func aStoredKeyThatIsNotANumberDoesNotBreakAppending() async throws {
        try await inList { list in
            let first = try await capture("first @\(list.name)", in: list)
            try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(first.id)","set":{"orderKey":"a0"}}"#)

            let second = try await capture("second @\(list.name)", in: list)

            #expect(try await storedOrder(in: list) == [first.id, second.id])
            #expect(try await moneta.todos(in: list.id).map(\.id) == [first.id, second.id])
        }
    }

    @Test func aRecordThatCannotBeReadIsSkipped() async throws {
        try await inList { list in
            let good = try await capture("good @\(list.name)", in: list)
            let broken = "e2e-broken-\(UUID().uuidString.prefix(8))"
            try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","set":{"listId":"\#(list.id)","orderKey":"5"}}"#)
            do {
                #expect(try await moneta.todos(in: list.id).map(\.id) == [good.id])
                _ = try await moneta.completeTodo(good.id)
                #expect(try await moneta.todo(good.id).completedAt != nil)
                _ = try await capture("later @\(list.name)", in: list)
                #expect(try await moneta.todos(in: list.id).count == 2)
            } catch {
                try? await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","delete":true}"#)
                throw error
            }
            try await raw(#"{"patchId":"e2e-\#(UUID().uuidString)","kind":"todo","id":"\#(broken)","delete":true}"#)
        }
    }

    @Test func aListIsDeletedAfterAllItsTodos() async throws {
        let list = try await moneta.addTodoList(name: e2eName())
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
            try? await moneta.deleteTodoList(list.id)
            throw error
        }

        let before = try await changes().seq
        try await moneta.deleteTodoList(list.id)

        let records = try await changes(since: before).records
        let listDeletedAt = try #require(records["list/\(list.id)"]?["deletedAt"] as? Int)
        for id in ids {
            let todoDeletedAt = try #require(records["todo/\(id)"]?["deletedAt"] as? Int)
            #expect(todoDeletedAt <= listDeletedAt)
        }
    }

    @Test func todosWithoutAListLandInTheInboxAndDueTodayShowsInToday() async throws {
        let added = try await moneta.addTodo({
            var todo = Todo(title: "\(e2eName()) inbox")
            todo.due = .day(Calendar.current.startOfDay(for: .now))
            return todo
        }())
        do {
            #expect(try await body("todo", added.id)["listId"] as? String == "inbox")
            #expect(try await moneta.todos(in: "Inbox").contains { $0.id == added.id })
            #expect(try await moneta.todos(in: nil).contains { $0.id == added.id })
            #expect(try await moneta.todos(in: nil).first { $0.id == added.id }?.group() == .today)
        } catch {
            try? await moneta.deleteTodo(added.id)
            throw error
        }
        try await moneta.deleteTodo(added.id)
        #expect(try await isDeleted("todo", added.id))
    }

    @Test func wrongIDsAndTheInboxFailWithoutWriting() async throws {
        await #expect(throws: HTTPError.self) { try await moneta.todo("no-such-todo") }
        await #expect(throws: HTTPError.self) { try await moneta.todoList("no-such-list") }
        await #expect(throws: HTTPError.self) { try await moneta.reorderTodo("no-such-todo", after: nil) }
        await #expect(throws: HTTPError.self) { try await moneta.deleteTodoList("inbox") }
        await #expect(throws: HTTPError.self) { try await moneta.deleteTodoList("no-such-list") }
        await #expect(throws: HTTPError.self) { try await moneta.deleteTodo("no-such-todo") }
        await #expect(throws: HTTPError.self) { try await moneta.reorderTodoList("inbox", after: nil) }
        await #expect {
            try await moneta.renameTodoList("inbox", to: "Mine")
        } throws: {
            ($0 as? HTTPError)?.message == "Inbox is built in and cannot be renamed"
        }
        await #expect(throws: HTTPError.self) { try await moneta.renameTodoList("Inbox", to: "Mine") }
        #expect(try await stored()["list/inbox"] == nil)
        #expect(try await moneta.todoLists().contains { $0.id == "inbox" })
    }
}

private func e2eName() -> String {
    "e2e\(Int(Date.now.timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
}

private let staleSweep = Task {
    let moneta = Moneta(backend: URL(string: ProcessInfo.processInfo.environment["MONETA_BACKEND"]!)!)
    for list in try await moneta.todoLists() {
        if isStale(list.name) {
            try await moneta.deleteTodoList(list.id)
            continue
        }
        for todo in try await moneta.todos(in: list.id) where isStale(todo.title) {
            try await moneta.deleteTodo(todo.id)
        }
    }
}

private func isStale(_ name: String) -> Bool {
    guard name.hasPrefix("e2e") else { return false }
    guard let created = Int(name.dropFirst(3).prefix { $0 != "-" }) else { return false }
    return created < Int(Date.now.timeIntervalSince1970) - 3600
}
