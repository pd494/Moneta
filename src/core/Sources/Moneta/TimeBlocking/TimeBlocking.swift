import Foundation

extension Todo {
    public var blockMinutes: Int { estimateMinutes ?? 30 }
}

extension EventEdit {
    public mutating func block(_ todo: Todo) {
        title = todo.title
        properties = ["monetaTodo": todo.id, "monetaBlock": "1", "monetaDone": todo.completedAt == nil ? "" : "true"]
    }
}

extension Event {
    package var done: Bool { extendedProperties?["shared"]?["monetaDone"] != nil }
    public var todo: String? { extendedProperties?["shared"]?["monetaTodo"] }
}

package struct TimeBlocking: Sendable {
    let calendars: Calendars
    let events: Events

    package func block(_ todo: Todo, in calendar: String?, _ edit: EventEdit) async throws -> Event {
        let existing = try await blocks(of: [todo]).first
        var edit = edit
        edit.block(todo)
        if edit.allDay == true {
            edit.end = edit.start
        } else if existing?.start.isDay ?? true {
            edit.length = todo.blockMinutes
        }
        guard let existing else { return try await events.create(in: calendar ?? "primary", edit) }
        if let calendar, calendar != existing.calendar { edit.calendar = calendar }
        return try await events.patch(existing, in: existing.calendar!, edit)
    }

    package func blocks(of todos: [Todo]) async throws -> [Event] {
        guard !todos.isEmpty else { return [] }
        let writable = try await calendars.list().filter { $0.accessRole == .owner || $0.accessRole == .writer }.map(\.id)
        guard !writable.isEmpty else { return [] }
        let ids = Set(todos.map(\.id))
        let filter = todos.count == 1 ? "monetaTodo=\(todos[0].id)" : "monetaBlock=1"
        return try await events.list(in: writable, shared: filter).filter { ids.contains($0.todo ?? "") }
    }

    package func unblock(_ todos: [Todo]) async throws {
        for block in try await blocks(of: todos) {
            try await events.delete(block.id, in: block.calendar!)
        }
    }

    func markBlocks(_ todo: Todo, done: Bool) async throws {
        var edit = EventEdit()
        edit.properties = ["monetaDone": done ? "true" : ""]
        for block in try await blocks(of: [todo]) where block.done != done {
            _ = try await events.patch(block, in: block.calendar!, edit)
        }
    }

    func updateBlocks(_ todo: Todo, from old: Todo) async throws {
        guard todo.title != old.title || todo.estimateMinutes != old.estimateMinutes else { return }
        for block in try await blocks(of: [todo]) {
            var edit = EventEdit()
            edit.title = todo.title
            if todo.estimateMinutes != old.estimateMinutes, !block.start.isDay { edit.length = todo.blockMinutes }
            _ = try await events.patch(block, in: block.calendar!, edit)
        }
    }
}
