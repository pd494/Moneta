public struct EventWrite: Codable, Sendable {
    public enum Call: Codable, Sendable {
        case create(EventEdit, calendar: String)
        case edit(String, calendar: String, scope: Scope, EventEdit)
        case delete(String, calendar: String, scope: Scope, notify: Notify)
        case respond(String, calendar: String, scope: Scope, Event.Response, comment: String?)
    }

    public let call: Call
    public let change: LoadedCalendars.Change

    public init(_ call: Call, change: LoadedCalendars.Change) {
        self.call = call
        self.change = change
    }

    public var mailingGuests: EventWrite {
        switch call {
        case .create(var edit, let calendar):
            edit.notify = .all
            return EventWrite(.create(edit, calendar: calendar), change: change)
        case .edit(let id, let calendar, let scope, var edit):
            edit.notify = .all
            return EventWrite(.edit(id, calendar: calendar, scope: scope, edit), change: change)
        case .delete(let id, let calendar, let scope, _):
            return EventWrite(.delete(id, calendar: calendar, scope: scope, notify: .all), change: change)
        case .respond:
            return self
        }
    }

    public var account: String? { (change.removed + change.added).first?.account }
}

extension Events {
    public func send(_ write: EventWrite) async throws {
        switch write.call {
        case .create(let edit, let calendar):
            _ = try await create(in: calendar, edit)
        case .edit(let id, let calendar, let scope, let edit):
            if scope == .all, try await alreadyMoved(write.change, in: edit.calendar ?? calendar) { return }
            do {
                _ = try await self.edit(id, in: calendar, scope: scope, edit)
            } catch where scope == .following && Events.gone(error) {
                guard try await finishedSplit(edit, write.change, in: calendar) else { throw error }
            }
        case .delete(let id, let calendar, let scope, let notify):
            do {
                try await delete(id, in: calendar, scope: scope, notify: notify)
            } catch where Events.gone(error) {}
        case .respond(let id, let calendar, let scope, let response, let comment):
            try await respond(to: id, in: calendar, scope: scope, response, comment: comment, notify: .all)
        }
    }

    private func alreadyMoved(_ change: LoadedCalendars.Change, in calendar: String) async throws -> Bool {
        guard let old = change.removed.first(where: { $0.recurrence != nil }), let new = change.added.first(where: { $0.id == old.id }),
            old.start.instant(in: .gmt) != new.start.instant(in: .gmt), let stored = try await found(old.id, in: calendar)
        else { return false }
        return stored.start.instant(in: .gmt) == new.start.instant(in: .gmt)
    }

    private func finishedSplit(_ edit: EventEdit, _ change: LoadedCalendars.Change, in calendar: String) async throws -> Bool {
        let destination = edit.calendar ?? calendar
        guard let id = edit.id, let following = try await found(id, in: destination) else { return false }
        guard let old = change.removed.first(where: { $0.recurrence != nil }), let stored = try await found(old.id, in: calendar),
            stored.recurrence == old.recurrence
        else { return true }
        try await removeEventResource(following.id, in: destination, notify: edit.notify)
        return false
    }

    private func found(_ id: String, in calendar: String) async throws -> Event? {
        do {
            return try await live(id, in: calendar)
        } catch where Events.gone(error) {
            return nil
        }
    }
}
