protocol CalendarService: Sendable {
    var backend: Backend { get }

    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T
}

extension CalendarService {
    func on(_ account: String?) -> any CalendarService { AccountCalendars(backend: backend, account: account) }

    @discardableResult
    func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type = JSON.self
    ) async throws -> T {
        try await answer(method, path, query: query, body: body, as: type)
    }
}

extension Google: CalendarService {
    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T {
        try await request(method, path, query: query, body: body, base: Self.calendarBase, as: type)
    }
}

struct AccountCalendars: CalendarService {
    let backend: Backend
    var account: String?

    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T {
        try await backend.calendarAccount(account).calendars(from: backend).answer(method, path, query: query, body: body, as: type)
    }
}

extension Account {
    func calendars(from backend: Backend) -> any CalendarService {
        kind == .microsoft ? Outlook(backend: backend, account: id) : Google(backend: backend, account: id)
    }
}
