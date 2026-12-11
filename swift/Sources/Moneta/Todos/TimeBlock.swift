import Foundation

extension Todo {
    var blockMinutes: Int { estimateMinutes ?? 30 }
}

extension Event {
    package var done: Bool { extendedProperties?["shared"]?["monetaDone"] != nil }
}

extension Moneta {
    package func block(_ todo: Todo, in calendar: String?, _ edit: EventEdit) async throws -> Event {
        let existing = try await blocks(todo).first
        var edit = edit
        edit.title = todo.title
        edit.properties = ["monetaTodo": todo.id, "monetaBlock": "1", "monetaDone": todo.completedAt == nil ? "" : "true"]
        if edit.allDay == true {
            edit.end = edit.start
        } else if existing?.start.isDay ?? true {
            edit.length = todo.blockMinutes
        }
        guard let existing else { return try await createEvent(in: calendar ?? "primary", edit) }
        if let calendar, calendar != existing.calendar { edit.calendar = calendar }
        return try await patch(existing, in: existing.calendar!, edit)
    }

    package func blocks(_ todo: Todo) async throws -> [Event] {
        try await blocks(of: [todo])
    }

    func blocks(of todos: [Todo]) async throws -> [Event] {
        guard !todos.isEmpty else { return [] }
        let writable = try await calendars().filter { $0.accessRole == .owner || $0.accessRole == .writer }.map(\.id)
        guard !writable.isEmpty else { return [] }
        let ids = Set(todos.map(\.id))
        let filter = todos.count == 1 ? "monetaTodo=\(todos[0].id)" : "monetaBlock=1"
        return try await events(in: writable, shared: filter).filter { ids.contains($0.extendedProperties?["shared"]?["monetaTodo"] ?? "") }
    }

    package func unblock(_ todos: [Todo]) async throws {
        for block in try await blocks(of: todos) {
            try await deleteEvent(block.id, in: block.calendar!)
        }
    }

    func markBlocks(_ todo: Todo, done: Bool) async throws {
        var edit = EventEdit()
        edit.properties = ["monetaDone": done ? "true" : ""]
        for block in try await blocks(todo) where block.done != done {
            _ = try await patch(block, in: block.calendar!, edit)
        }
    }

    func updateBlocks(_ todo: Todo, from old: Todo) async throws {
        guard todo.title != old.title || todo.estimateMinutes != old.estimateMinutes else { return }
        for block in try await blocks(todo) {
            var edit = EventEdit()
            edit.title = todo.title
            if todo.estimateMinutes != old.estimateMinutes, !block.start.isDay { edit.length = todo.blockMinutes }
            _ = try await patch(block, in: block.calendar!, edit)
        }
    }
}
