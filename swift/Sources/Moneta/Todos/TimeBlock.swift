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
        edit.properties = ["monetaTodo": todo.id, "monetaDone": todo.completedAt == nil ? "" : "true"]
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
        var writable: [String] = []
        for entry in try await calendars() where entry.accessRole == .owner || entry.accessRole == .writer {
            writable.append(entry.id)
        }
        return try await events(in: writable, shared: "monetaTodo=\(todo.id)")
    }

    package func unblock(_ todo: Todo) async throws {
        for block in try await blocks(todo) {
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
