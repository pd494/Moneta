import Foundation

struct RecordProjection: Sendable {
    private(set) var todos: [TodoID: TodoItem] = [:]
    private(set) var lists: [TodoListID: TodoList] = [:]

    init(remote: [RecordKey: RecordBody], outbox: [OutboxEntry]) {
        var bodies = remote
        bodies[.list(.inbox)] = TodoList.inbox.recordBody.merging(remote[.list(.inbox)] ?? [:]) { $1 }
        var marks: [RecordKey: SyncMark] = [:]
        for entry in outbox {
            guard case .record(let patch) = entry.op else { continue }
            guard entry.state == .ready, marks[patch.record] != .failed else {
                marks[patch.record] = .failed
                continue
            }
            marks[patch.record] = .pending
            switch patch.change {
            case .set(let fields): bodies[patch.record] = (bodies[patch.record] ?? [:]).merging(fields) { $1 }
            case .delete: bodies[patch.record] = nil
            }
        }
        var archived: Set<TodoListID> = []
        for (key, body) in bodies where key.kind == .list {
            guard let id = TodoListID(key.id) else { continue }
            if body["archived"]?.bool == true {
                archived.insert(id)
            } else {
                lists[id] = TodoList(id, body: body)
            }
        }
        for (key, body) in bodies where key.kind == .todo {
            guard let id = TodoID(key.id), let todo = Todo(id, body: body), !archived.contains(todo.list) else { continue }
            todos[id] = TodoItem(todo: todo, sync: marks[key] ?? .synced)
        }
    }

    var sortedLists: [TodoList] {
        lists.values.sorted { ($0.order, $0.id.rawValue) < ($1.order, $1.id.rawValue) }
    }

    func todos(in list: TodoListID) -> [Todo] {
        todos.values.map(\.todo).filter { $0.list == list }.sorted { ($0.order, $0.id.rawValue) < ($1.order, $1.id.rawValue) }
    }

    func todos(_ filter: TodoFilter, now: Date, zone: TimeZone) -> [TodoItem] {
        todos.values.filter { filter.matches($0.todo, now: now, zone: zone) }.sorted { position(of: $0.todo) < position(of: $1.todo) }
    }

    private func position(of todo: Todo) -> (OrderKey, String, OrderKey, String) {
        (lists[todo.list]?.order ?? .middle, todo.list.rawValue, todo.order, todo.id.rawValue)
    }
}

extension StoreReader {
    func records() throws -> RecordProjection {
        try RecordProjection(remote: remoteRecordBodies(), outbox: outbox())
    }
}
