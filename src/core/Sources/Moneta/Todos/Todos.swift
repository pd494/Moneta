import Foundation

private struct Changes: Decodable {
    let seq: Int
    let records: [Stored]
    let more: Bool
}

private struct Stored: Decodable {
    let kind: String
    let id: String
    let body: JSON
    let seq: Int
    let deletedAt: Double?
}

private let patchesPerRequest = 200
private let gap = 1 << 32

public struct Todos: Sendable {
    let backend: Backend
    let issues: Issues
    let timeBlocking: TimeBlocking

    package func lists() async throws -> [TodoList] {
        var lists = try await records("list", as: TodoList.self)
        lists.sort { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
        if !lists.contains(where: { $0.id == "inbox" }) {
            lists.insert(TodoList(id: "inbox", name: "Inbox", orderKey: ""), at: 0)
        }
        return lists
    }

    public func everything() async throws -> (lists: [TodoList], todos: [Todo]) {
        async let lists = self.lists()
        async let todos = records("todo", as: Todo.self)
        return try await (lists, todos.sorted(by: inListOrder))
    }

    package func list(_ nameOrID: String) async throws -> TodoList {
        for list in try await lists() where list.id == nameOrID || list.name.lowercased() == nameOrID.lowercased() {
            return list
        }
        throw HTTPError(404, "no list named \(nameOrID)")
    }

    @discardableResult public func addList(name: String, id: String = Todo.newID()) async throws -> TodoList {
        try check(listName: name)
        var list = TodoList(id: id, name: name, orderKey: "")
        let siblings = try await lists().filter { $0.id != "inbox" }.map { ($0.id, $0.orderKey) }
        var keys = try appendedKeys([list.id], to: siblings)
        list.orderKey = keys.removeValue(forKey: list.id)!
        try await write([set("list", list.id, try fields(list))] + keyPatches("list", keys))
        return list
    }

    @discardableResult public func renameList(_ id: String, to name: String) async throws -> TodoList {
        var list = try await list(id)
        guard list.id != "inbox" else { throw HTTPError(400, "Inbox is built in and cannot be renamed") }
        try check(listName: name)
        list.name = name
        try await write([set("list", list.id, try fields(list))])
        return list
    }

    public func reorderList(_ id: String, after previous: String?) async throws {
        let lists = try await lists().filter { $0.id != "inbox" }
        guard lists.contains(where: { $0.id == id }) else { throw HTTPError(404, "no list \(id)") }
        let keys = try Self.orderKeys(placing: [id], after: previous, among: lists.map { ($0.id, $0.orderKey) })
        try await write(keyPatches("list", keys))
    }

    package func deleteList(_ id: String) async throws {
        let list = try await list(id)
        guard list.id != "inbox" else { throw HTTPError(400, "Inbox cannot be deleted") }
        let todos = try await records("todo", as: Todo.self).filter { $0.listId == list.id }
        try await write(todos.map { remove("todo", $0.id) } + [remove("list", list.id)])
        try await timeBlocking.unblock(todos)
    }

    public func dissolveList(_ id: String) async throws {
        let list = try await list(id)
        guard list.id != "inbox" else { throw HTTPError(400, "Inbox cannot be deleted") }
        let all = try await records("todo", as: Todo.self)
        let moved = all.filter { $0.listId == list.id }.sorted(by: inListOrder)
        var keys = try appendedKeys(moved.map(\.id), to: all.filter { $0.listId == "inbox" }.map { ($0.id, $0.orderKey) })
        let moves = moved.map { set("todo", $0.id, ["listId": .string("inbox"), "orderKey": .string(keys.removeValue(forKey: $0.id)!)]) }
        try await write(moves + keyPatches("todo", keys) + [remove("list", list.id)])
    }

    package func todo(_ id: String) async throws -> Todo {
        try find(id, in: try await records("todo", as: Todo.self))
    }

    package func all(in list: String = "inbox") async throws -> [Todo] {
        let id = try await self.list(list).id
        let todos = try await records("todo", as: Todo.self).filter { $0.listId == id }
        return todos.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
    }

    package func dueToday(in zone: TimeZone) async throws -> [Todo] {
        let calendar = Calendar.gregorian(zone)
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.adding(days: 1, to: today)
        var shown: [Todo] = []
        for todo in try await records("todo", as: Todo.self) {
            guard let due = todo.due?.date(in: zone), due < tomorrow else { continue }
            if due >= today || todo.completedAt == nil { shown.append(todo) }
        }
        return shown.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
    }

    package func todo(of issue: Issue) async throws -> Todo? {
        try await records("todo", as: Todo.self).first { $0.source?.ref == issue.id }
    }

    package func setIssue(_ reference: Issue.Reference, open: Bool) async throws -> Issue {
        let issue = try await issues.issue(reference, open: open)
        if let todo = try await todo(of: issue), (todo.completedAt != nil) == open {
            _ = try await edit(todo.id) { $0.completedAt = open ? nil : .now }
        }
        return issue
    }

    package func importIssue(_ issue: Issue, into list: String = "inbox") async throws -> Todo {
        if let existing = try await todo(of: issue) { return existing }
        var todo = Todo(title: issue.title, listId: try await self.list(list).id)
        todo.source = IssueSource(
            provider: issue.kind == .linearIssue ? "linear" : "github", ref: issue.id, url: issue.url.absoluteString, title: issue.title,
            state: issue.isOpen ? "open" : "closed")
        return try await add(todo)
    }

    @discardableResult public func add(_ todo: Todo) async throws -> Todo {
        var todo = todo
        try todo.validate()
        let all = try await records("todo", as: Todo.self)
        var keys = try appendedKeys([todo.id], to: all.filter { $0.listId == todo.listId }.map { ($0.id, $0.orderKey) })
        todo.orderKey = keys.removeValue(forKey: todo.id)!
        try await write([set("todo", todo.id, try fields(todo))] + keyPatches("todo", keys))
        return todo
    }

    @discardableResult public func move(_ id: String, to list: String) async throws -> Todo {
        try await edit(id) { $0.move(to: list) }
    }

    package func edit(_ id: String, change: (inout Todo) async throws -> Void) async throws -> Todo {
        let all = try await records("todo", as: Todo.self)
        let old = try find(id, in: all)
        let (todo, patches) = try await changed(old, in: all, change: change)
        try await write(patches)
        try await applySideEffects(of: todo, from: old)
        return todo
    }

    @discardableResult public func reopen(_ old: Todo) async throws -> Todo {
        let todo = try await edit(old.id) { todo in
            todo.completedAt = nil
            if todo.repeat != nil { todo.due = old.due }
        }
        if todo.repeat != nil { try await timeBlocking.markBlocks(todo, done: false) }
        return todo
    }

    @discardableResult public func complete(_ id: String, in zone: TimeZone) async throws -> Todo {
        let all = try await records("todo", as: Todo.self)
        let old = try find(id, in: all)
        var (todo, patches) = try await changed(old, in: all) { todo in
            if let repeating = todo.repeat {
                todo.due = try repeating.next(after: todo.due, in: zone)
            } else {
                todo.completedAt = .now
            }
        }
        let repeated = todo.completedAt == nil
        if repeated {
            for child in subtodos(of: id, in: all) where child.completedAt != nil {
                patches.append(set("todo", child.id, ["completedAt": .null]))
            }
        }
        try await write(patches)
        try await applySideEffects(of: todo, from: old)
        if repeated { try await timeBlocking.markBlocks(todo, done: true) }
        return todo
    }

    package func duplicate(_ id: String) async throws -> Todo {
        let all = try await records("todo", as: Todo.self)
        let original = try find(id, in: all)
        let family = [original] + subtodos(of: id, in: all)
        var copies: [Todo] = []
        var newIDs: [String: String] = [:]
        for var copy in family {
            let copyID = Todo.newID()
            newIDs[copy.id] = copyID
            copy.id = copyID
            copy.completedAt = nil
            copy.source = nil
            if let parent = copy.parentId, let newParent = newIDs[parent] { copy.parentId = newParent }
            copies.append(copy)
        }
        let flat = family.sorted(by: inListOrder)
        let siblings = all.filter { $0.listId == original.listId }.map { ($0.id, $0.orderKey) }
        var keys = try Self.orderKeys(placing: flat.map { newIDs[$0.id]! }, after: flat.last!.id, among: siblings)
        var patches: [JSON] = []
        for index in copies.indices {
            copies[index].orderKey = keys.removeValue(forKey: copies[index].id)!
            patches.append(set("todo", copies[index].id, try fields(copies[index])))
        }
        try await write(patches + keyPatches("todo", keys))
        return copies[0]
    }

    package func reorder(_ id: String, after previous: String?) async throws {
        let all = try await records("todo", as: Todo.self)
        let todo = try find(id, in: all)
        let family = ([todo] + subtodos(of: id, in: all)).sorted(by: inListOrder)
        if let previous, family.contains(where: { $0.id == previous }) {
            throw HTTPError(400, "a todo cannot be placed after itself or its subtodos")
        }
        let siblings = all.filter { $0.listId == todo.listId }.map { ($0.id, $0.orderKey) }
        try await write(keyPatches("todo", try Self.orderKeys(placing: family.map(\.id), after: previous, among: siblings)))
    }

    package func delete(_ id: String) async throws {
        let all = try await records("todo", as: Todo.self)
        let todos = [try find(id, in: all)] + subtodos(of: id, in: all)
        try await write(todos.map { remove("todo", $0.id) })
        try await timeBlocking.unblock(todos)
    }

    private func changed(_ old: Todo, in all: [Todo], change: (inout Todo) async throws -> Void) async throws -> (Todo, [JSON]) {
        let id = old.id
        var todo = old
        try await change(&todo)
        try todo.validate()
        if let parent = todo.parentId, parent == id || subtodos(of: id, in: all).contains(where: { $0.id == parent }) {
            throw HTTPError(400, "a todo cannot be under itself or its subtodos")
        }
        let done = todo.completedAt != nil
        if done != (old.completedAt != nil), todo.source?.isIssue == true {
            todo.source?.state = done ? "closed" : "open"
        }
        var patches: [JSON] = []
        if todo.listId != old.listId {
            let children = subtodos(of: id, in: all)
            var keys = try appendedKeys([id] + children.map(\.id), to: all.filter { $0.listId == todo.listId }.map { ($0.id, $0.orderKey) })
            todo.orderKey = keys.removeValue(forKey: id)!
            for child in children {
                patches.append(set("todo", child.id, ["listId": .string(todo.listId), "orderKey": .string(keys.removeValue(forKey: child.id)!)]))
            }
            patches += keyPatches("todo", keys)
        }
        let before = try fields(old)
        let after = try fields(todo)
        var changes = after.filter { before[$0.key] != $0.value }
        for key in before.keys where after[key] == nil {
            changes[key] = .null
        }
        if !changes.isEmpty { patches.append(set("todo", id, changes)) }
        return (todo, patches)
    }

    private func applySideEffects(of todo: Todo, from old: Todo) async throws {
        let done = todo.completedAt != nil
        if done != (old.completedAt != nil) {
            if let source = todo.source, source.isIssue { try await setSource(source, open: !done) }
            try await timeBlocking.markBlocks(todo, done: done)
        }
        try await timeBlocking.updateBlocks(todo, from: old)
    }

    private func setSource(_ source: IssueSource, open: Bool) async throws {
        guard let reference = Issue.Reference(argument: source.url) else { throw HTTPError(400, "cannot read the issue link \(source.url)") }
        do {
            _ = try await issues.issue(reference, open: open)
        } catch let error as HTTPError where error.status == 404 || error.status == 410 {
            return
        }
    }

    private func records<T: Decodable>(_ kind: String, as type: T.Type) async throws -> [T] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let encoder = JSONEncoder()
        var items: [T] = []
        var latest: [String: Stored] = [:]
        var since = 0
        var more = true
        while more {
            let page = try await backend.request("GET", "v1/records", query: ["since": String(since), "live": "1"], as: Changes.self)
            for stored in page.records { latest[stored.kind + "/" + stored.id] = stored }
            since = page.seq
            more = page.more
        }
        for stored in latest.values.sorted(by: { $0.seq < $1.seq }) where stored.kind == kind && stored.deletedAt == nil {
            guard case .object(var body) = stored.body else { throw HTTPError(502, "the \(kind) \(stored.id) is not an object") }
            body["id"] = .string(stored.id)
            do {
                items.append(try decoder.decode(T.self, from: encoder.encode(body)))
            } catch {
                throw HTTPError(502, "cannot read the \(kind) \(stored.id): \(error)")
            }
        }
        return items
    }

    private func write(_ patches: [JSON]) async throws {
        for start in stride(from: 0, to: patches.count, by: patchesPerRequest) {
            let batch = Array(patches[start..<min(start + patchesPerRequest, patches.count)])
            _ = try await backend.request("POST", "v1/records/patches", body: ["patches": .array(batch)], as: JSON.self)
        }
    }

    private func set(_ kind: String, _ id: String, _ fields: [String: JSON]) -> JSON {
        ["patchId": .string(UUID().uuidString), "kind": .string(kind), "id": .string(id), "set": .object(fields)]
    }

    private func remove(_ kind: String, _ id: String) -> JSON {
        ["patchId": .string(UUID().uuidString), "kind": .string(kind), "id": .string(id), "delete": .bool(true)]
    }

    private func check(listName name: String) throws {
        if name.allSatisfy(\.isWhitespace) { throw HTTPError(400, "a list needs a name") }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "inbox" { throw HTTPError(400, "Inbox is built in") }
    }

    private func find(_ id: String, in todos: [Todo]) throws -> Todo {
        guard let todo = todos.first(where: { $0.id == id }) else { throw HTTPError(404, "no todo \(id)") }
        return todo
    }

    private func keyPatches(_ kind: String, _ keys: [String: String]) -> [JSON] {
        keys.map { set(kind, $0, ["orderKey": .string($1)]) }
    }

    private func fields<T: Encodable>(_ value: T) throws -> [String: JSON] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Int((date.timeIntervalSince1970 * 1000).rounded()))
        }
        var fields = try JSONDecoder().decode([String: JSON].self, from: encoder.encode(value))
        fields["id"] = nil
        return fields
    }

    private func inListOrder(_ first: Todo, _ second: Todo) -> Bool {
        (first.orderKey, first.id) < (second.orderKey, second.id)
    }

    private func subtodos(of id: String, in todos: [Todo]) -> [Todo] {
        var found: [Todo] = []
        var parents: Set = [id]
        let ordered = todos.sorted(by: inListOrder)
        var grew = true
        while grew {
            grew = false
            for todo in ordered where !parents.contains(todo.id) && todo.parentId.map(parents.contains) == true {
                found.append(todo)
                parents.insert(todo.id)
                grew = true
            }
        }
        return found
    }

    private static func orderKey(_ value: Int) -> String {
        String(format: "%019ld", value)
    }

    private func appendedKeys(_ ids: [String], to siblings: [(id: String, orderKey: String)]) throws -> [String: String] {
        let last = siblings.max { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
        return try Self.orderKeys(placing: ids, after: last?.id, among: siblings)
    }

    static func orderKeys(placing ids: [String], after previous: String?, among items: [(id: String, orderKey: String)]) throws -> [String: String] {
        var others = items.filter { !ids.contains($0.id) }.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
        var index = 0
        if let previous {
            guard let found = others.firstIndex(where: { $0.id == previous }) else { throw HTTPError(404, "no item \(previous)") }
            index = found + 1
        }
        let lower = index > 0 ? Int(others[index - 1].orderKey) : nil
        let upper = index < others.count ? Int(others[index].orderKey) : nil
        let readable = (index == 0 || lower != nil) && (index == others.count || upper != nil)
        let count = ids.count
        let (first, step) =
            switch (lower, upper) {
            case let (lower?, upper?): (lower, (upper - lower) / (count + 1))
            case let (lower?, nil): (lower, gap)
            case let (nil, upper?): (upper - (count + 1) * gap, gap)
            case (nil, nil): (1 << 62 - gap, gap)
            }
        if readable && step > 0 && first >= 0 {
            var keys: [String: String] = [:]
            for (position, id) in ids.enumerated() {
                keys[id] = orderKey(first + (position + 1) * step)
            }
            return keys
        }
        others.insert(contentsOf: ids.map { ($0, "") }, at: index)
        var keys: [String: String] = [:]
        for (position, item) in others.enumerated() {
            keys[item.id] = orderKey((1 << 62) + position * gap)
        }
        return keys
    }
}
