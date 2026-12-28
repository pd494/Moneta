protocol CalendarService: Sendable {
    var backend: Backend { get }
    var kind: AccountKind { get }

    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T
}

extension CalendarService {
    @discardableResult
    func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type = JSON.self
    ) async throws -> T {
        try await answer(method, path, query: query, body: body, as: type)
    }
}

extension Google: CalendarService {
    var kind: AccountKind { .google }

    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T {
        try await request(method, path, query: query, body: body, base: Self.calendarBase, as: type)
    }
}

extension Backend {
    nonisolated func calendarService(for kind: AccountKind) -> any CalendarService {
        kind == .microsoft ? Outlook(backend: self) : Google(backend: self)
    }
}

extension Calendars {
    package func on(_ kind: AccountKind) -> Calendars {
        Calendars(google: google.backend.calendarService(for: kind))
    }
}

extension Events {
    public func on(_ kind: AccountKind) -> Events {
        Events(google: google.backend.calendarService(for: kind), calendars: calendars.on(kind))
    }
}

extension FindTime {
    package func on(_ kind: AccountKind) -> FindTime {
        FindTime(google: google.backend.calendarService(for: kind))
    }
}
