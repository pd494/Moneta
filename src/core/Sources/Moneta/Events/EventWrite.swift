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

    public var account: String? { (change.removed + change.added).first?.account }
}

extension Events {
    public func send(_ write: EventWrite) async throws {
        switch write.call {
        case .create(let edit, let calendar):
            _ = try await create(in: calendar, edit)
        case .edit(let id, let calendar, let scope, let edit):
            _ = try await self.edit(id, in: calendar, scope: scope, edit)
        case .delete(let id, let calendar, let scope, let notify):
            do {
                try await delete(id, in: calendar, scope: scope, notify: notify)
            } catch where Events.gone(error) {}
        case .respond(let id, let calendar, let scope, let response, let comment):
            try await respond(to: id, in: calendar, scope: scope, response, comment: comment, notify: .all)
        }
    }
}
