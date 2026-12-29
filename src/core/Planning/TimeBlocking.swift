import Foundation

extension Todo {
    public var blockMinutes: Int { estimateMinutes ?? 30 }
}

extension EventEdit {
    public mutating func block(_ todo: Todo, over existing: Event? = nil) {
        title = todo.title
        properties = ["monetaTodo": todo.id, "monetaBlock": "1", "monetaDone": todo.completedAt == nil ? "" : "true"]
        keepLink(of: todo, over: existing)
    }

    public mutating func keepLink(of todo: Todo, over existing: Event?) {
        guard let link = todo.issue?.url.absoluteString else { return }
        let notes = description ?? existing?.description ?? ""
        if !notes.contains(link) { description = notes.isEmpty ? link : "\(notes)\n\(link)" }
    }
}

extension Event {
    public var done: Bool { extendedProperties?["shared"]?["monetaDone"] != nil }
    public var todo: String? { extendedProperties?["shared"]?["monetaTodo"] }
}

package struct TimeBlocking: Sendable {
    let events: Events

    package func block(_ todo: Todo, in calendar: String?, _ edit: EventEdit) async throws -> Event {
        let existing = try await blocks(of: [todo]).first
        var edit = edit
        edit.block(todo, over: existing)
        if edit.allDay == true {
            edit.end = edit.start
        } else if existing?.start.isDay ?? true {
            edit.length = todo.blockMinutes
        }
        guard let existing else { return try await events.create(in: calendar ?? "primary", edit) }
        if let calendar, calendar != existing.calendar { edit.calendar = calendar }
        return try await events.on(existing.account).patch(existing, in: existing.calendar!, edit)
    }

    package func blocks(of todos: [Todo]) async throws -> [Event] {
        guard !todos.isEmpty else { return [] }
        let ids = Set(todos.map(\.id))
        let filter = todos.count == 1 ? "monetaTodo=\(todos[0].id)" : "monetaBlock=1"
        let accounts = try await events.service.backend.linkedCalendarAccounts()
        let active = accounts.filter { $0.status == .active }
        var searched: Set<String> = []
        var found: [Event] = []
        for account in active.isEmpty ? accounts : active {
            let events = events.on(account.id)
            let writable = try await events.calendars.list().filter(\.writable).map(\.id).filter { searched.insert($0).inserted }
            guard !writable.isEmpty else { continue }
            for var block in try await events.list(in: writable, shared: filter) where ids.contains(block.todo ?? "") {
                block.account = account.id
                found.append(block)
            }
        }
        return found
    }

    package func unblock(_ todos: [Todo]) async throws {
        for block in try await blocks(of: todos) {
            try await events.on(block.account).delete(block.id, in: block.calendar!)
        }
    }

    func markBlocks(_ todo: Todo, done: Bool, only ids: [String]? = nil) async throws {
        var edit = EventEdit()
        edit.properties = ["monetaDone": done ? "true" : ""]
        for block in try await blocks(of: [todo]) where block.done != done && ids?.contains(block.id) != false {
            _ = try await events.on(block.account).patch(block, in: block.calendar!, edit)
        }
    }

    func updateBlocks(_ todo: Todo, from old: Todo) async throws {
        for block in try await blocks(of: [todo]) {
            var edit = EventEdit()
            edit.title = todo.title
            edit.keepLink(of: todo, over: block)
            if todo.estimateMinutes != old.estimateMinutes, !block.start.isDay { edit.length = todo.blockMinutes }
            _ = try await events.on(block.account).patch(block, in: block.calendar!, edit)
        }
    }
}
