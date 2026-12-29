import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "todos")
private let gap = 1 << 32

private struct SavedSetting: Decodable {
    let id: String
    let value: String
}

public struct Todos: Sendable {
    let backend: Backend
    let issues: Issues
    let timeBlocking: TimeBlocking
    let cache: TodoCache?

    package func lists() async throws -> [TodoList] {
        var lists = try await records("list", as: TodoList.self)
        if !lists.contains(where: { $0.id == Todo.inbox }) { lists.append(TodoList(id: Todo.inbox, name: "Inbox", orderKey: "0")) }
        return lists.sorted { ($0.orderKey, $0.id) < ($1.orderKey, $1.id) }
    }

    public func everything() async throws -> (lists: [TodoList], todos: [Todo]) {
        async let lists = self.lists()
        async let todos = records("todo", as: Todo.self)
        let known = try await Set(lists.map(\.id))
        let homed = try await todos.map { todo in
            var todo = todo
            if !known.contains(todo.listId) { todo.listId = Todo.inbox }
            return todo
        }
        return try await (lists, homed.sorted(by: inListOrder))
    }

    package func list(_ nameOrID: String) async throws -> TodoList {
        for list in try await lists() where list.id == nameOrID || list.name.lowercased() == nameOrID.lowercased() {
            return list
        }
        throw HTTPError(404, "no list named \(nameOrID)")
    }

    @discardableResult public func addList(name: String, id: String = Todo.newID(), look: CategoryLook? = nil) async throws -> TodoList {
        try check(listName: name)
        var list = TodoList(id: id, name: name, orderKey: "", look: look)
        let siblings = try await lists()
        var keys = try appendedKeys([list.id], to: siblings.map { ($0.id, $0.orderKey) })
        list.orderKey = keys.removeValue(forKey: list.id)!
        try await write([set("list", list.id, try fields(list))] + orderPatches(keys, for: siblings))
        return list
    }

    @discardableResult public func renameList(_ id: String, to name: String) async throws -> TodoList {
        var list = try await list(id)
        if list.id != Todo.inbox || name.allSatisfy(\.isWhitespace) { try check(listName: name) }
        list.name = name
        try await write([set("list", list.id, ["name": .string(name), "orderKey": .string(list.orderKey)])])
        return list
    }

    public func styleList(_ id: String, as look: CategoryLook) async throws {
        let list = try await list(id)
        var fields = ["look": try JSON(look)]
        if list.id == Todo.inbox { fields.merge(["name": .string(list.name), "orderKey": .string(list.orderKey)]) { $1 } }
        try await write([set("list", list.id, fields)])
    }

    public func settings() async throws -> [String: String] {
        let settings = try await records("setting", as: SavedSetting.self)
        return Dictionary(settings.map { ($0.id, $0.value) }) { $1 }
    }

    public func saveSetting(_ id: String, _ value: String) async throws {
        try await write([set("setting", id, ["value": .string(value)])])
    }

    public func reorderList(_ id: String, after previous: String?) async throws {
        let lists = try await lists()
        guard lists.contains(where: { $0.id == id }) else { throw HTTPError(404, "no list \(id)") }
        let keys = try Self.orderKeys(placing: [id], after: previous, among: lists.map { ($0.id, $0.orderKey) })
        try await write(orderPatches(keys, for: lists))
    }

    package func deleteList(_ id: String) async throws {
        let list = try await list(id)
        guard list.id != Todo.inbox else { throw HTTPError(400, "Inbox cannot be deleted") }
        let todos = try await records("todo", as: Todo.self).filter { $0.listId == list.id }
        try await write(todos.map { remove("todo", $0.id) } + [remove("list", list.id)], then: [.unblock(todos)])
    }

    public func dissolveList(_ id: String) async throws {
        let list = try await list(id)
        guard list.id != Todo.inbox else { throw HTTPError(400, "Inbox cannot be deleted") }
        let all = try await records("todo", as: Todo.self)
        let moves = all.filter { $0.listId == list.id }.map { set("todo", $0.id, ["listId": .string(Todo.inbox)]) }
        try await write(moves + [remove("list", list.id)])
    }

    package func todo(_ id: String) async throws -> Todo {
        try find(id, in: try await records("todo", as: Todo.self))
    }

    package func all(in list: String) async throws -> [Todo] {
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

    package func importIssue(_ issue: Issue, into list: String = Todo.inbox) async throws -> Todo {
        try await add(Todo(issue, listId: try await self.list(list).id))
    }

    @discardableResult public func add(_ todo: Todo) async throws -> Todo {
        var todo = todo
        try todo.validate()
        let all = try await records("todo", as: Todo.self)
        if let ref = todo.source?.ref, let existing = all.first(where: { $0.source?.ref == ref }) { return existing }
        var keys = try appendedKeys([todo.id], to: all.map { ($0.id, $0.orderKey) })
        todo.orderKey = keys.removeValue(forKey: todo.id)!
        try await write([set("todo", todo.id, try fields(todo))] + keyPatches("todo", keys))
        return todo
    }

    @discardableResult public func move(_ id: String, to list: String) async throws -> Todo {
        try await edit(id) { $0.move(to: list) }
    }

    @discardableResult public func edit(_ id: String, change: (inout Todo) async throws -> Void) async throws -> Todo {
        try await edit(id, then: { _ in [] }, change: change)
    }

    private func edit(_ id: String, then extra: (Todo) -> [TodoWrite.Effect], change: (inout Todo) async throws -> Void) async throws -> Todo {
        let all = try await records("todo", as: Todo.self)
        let old = try find(id, in: all)
        let (todo, patches) = try await changed(old, in: all, change: change)
        try await write(patches, then: effects(of: todo, from: old) + extra(todo))
        return todo
    }

    @discardableResult public func reopen(_ old: Todo, blocks: [String]? = nil) async throws -> Todo {
        try await edit(old.id, then: { $0.repeat == nil ? [] : [.markBlocks($0, done: false, only: blocks)] }) { todo in
            todo.completedAt = nil
            if todo.repeat != nil { todo.due = old.due }
        }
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
        try await write(patches, then: effects(of: todo, from: old) + (repeated ? [.markBlocks(todo, done: true)] : []))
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
        let siblings = all.map { ($0.id, $0.orderKey) }
        var keys = try Self.orderKeys(placing: flat.map { newIDs[$0.id]! }, after: flat.last!.id, among: siblings)
        var patches: [JSON] = []
        for index in copies.indices {
            copies[index].orderKey = keys.removeValue(forKey: copies[index].id)!
            patches.append(set("todo", copies[index].id, try fields(copies[index])))
        }
        try await write(patches + keyPatches("todo", keys))
        return copies[0]
    }

    public func reorder(_ id: String, after previous: String?) async throws {
        let all = try await records("todo", as: Todo.self)
        let todo = try find(id, in: all)
        let family = ([todo] + subtodos(of: id, in: all)).sorted(by: inListOrder)
        if let previous, family.contains(where: { $0.id == previous }) {
            throw HTTPError(400, "a todo cannot be placed after itself or its subtodos")
        }
        let siblings = all.map { ($0.id, $0.orderKey) }
        try await write(keyPatches("todo", try Self.orderKeys(placing: family.map(\.id), after: previous, among: siblings)))
    }

    public func delete(_ id: String) async throws {
        let all = try await records("todo", as: Todo.self)
        let todos = [try find(id, in: all)] + subtodos(of: id, in: all)
        try await write(todos.map { remove("todo", $0.id) }, then: [.unblock(todos)])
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
            patches = children.map { set("todo", $0.id, ["listId": .string(todo.listId)]) }
        }
        let before = try fields(old)
        let after = try fields(todo)
        var changes = after.filter { before[$0.key] != $0.value }
        for key in before.keys where after[key] == nil {
            changes[key] = key == "notes" ? .string("") : .null
        }
        if !changes.isEmpty { patches.append(set("todo", id, changes)) }
        return (todo, patches)
    }

    private func effects(of todo: Todo, from old: Todo) -> [TodoWrite.Effect] {
        var effects: [TodoWrite.Effect] = []
        let done = todo.completedAt != nil
        if done != (old.completedAt != nil) {
            if let source = todo.source, source.isIssue { effects.append(.setIssue(source, open: !done)) }
            effects.append(.markBlocks(todo, done: done))
        }
        if todo.title != old.title || todo.estimateMinutes != old.estimateMinutes { effects.append(.updateBlocks(todo, from: old)) }
        return effects
    }

    private func records<T: Decodable>(_ kind: String, as type: T.Type) async throws -> [T] {
        if let cache {
            return try await cache.bodies(kind).compactMap { id, body in
                do {
                    return try Self.decoded(body, kind: kind, id: id)
                } catch {
                    log.error("\(error.localizedDescription)")
                    return nil
                }
            }
        }
        var latest: [String: TodoRecord] = [:]
        var since = 0
        var more = true
        while more {
            let page = try await changes(since: since)
            for record in page.records where record.kind == kind { latest[record.id] = record }
            since = page.seq
            more = page.more
        }
        return try latest.values.sorted { $0.seq < $1.seq }.filter { $0.deletedAt == nil }.map { record in
            guard case .object(let body) = record.body else { throw HTTPError(502, "the \(kind) \(record.id) is not an object") }
            return try Self.decoded(body, kind: kind, id: record.id)
        }
    }

    private static func decoded<T: Decodable>(_ body: [String: JSON], kind: String, id: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do {
            return try decoder.decode(T.self, from: JSONEncoder().encode(body.merging(["id": .string(id)]) { _, new in new }))
        } catch {
            throw HTTPError(502, "cannot read the \(kind) \(id): \(error)")
        }
    }

    private func write(_ patches: [JSON], then effects: [TodoWrite.Effect] = []) async throws {
        if patches.isEmpty && effects.isEmpty { return }
        if let cache { return try await cache.add(TodoWrite(patches: patches, effects: effects)) }
        try await send(patches)
        for effect in effects { try await perform(effect) }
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

    private func orderPatches(_ keys: [String: String], for lists: [TodoList]) -> [JSON] {
        lists.compactMap { list in
            keys[list.id].map { key in
                var fields: [String: JSON] = ["orderKey": .string(key)]
                if list.id == Todo.inbox { fields["name"] = .string(list.name) }
                return set("list", list.id, fields)
            }
        }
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
