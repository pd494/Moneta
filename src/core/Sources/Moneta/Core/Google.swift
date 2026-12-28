import Foundation

struct Google: Sendable {
    static let calendarBase = "https://www.googleapis.com/calendar/v3/"
    let backend: Backend
    var account: String?

    @discardableResult
    func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil,
        base: String = calendarBase, as type: T.Type = JSON.self
    ) async throws -> T {
        guard let url = URL(string: base + path) else { throw HTTPError(400, "cannot build a Google URL from \(path)") }
        let token = try await backend.accessToken(for: .google, account: account)
        do {
            return try await send(method, url, query: query, bearer: token, provider: "Google", body: body, as: type)
        } catch let error as HTTPError where error.status == 401 {
            return try await send(method, url, query: query, bearer: backend.accessToken(for: .google, account: account, replacing: token), provider: "Google", body: body, as: type)
        }
    }
}

extension CalendarService {
    func list<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type) async throws -> [T] {
        try await listing(path, query: query, as: type).items
    }

    func listing<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type) async throws -> (items: [T], syncToken: String?) {
        var query = query
        var all: [T] = []
        var syncToken: String?
        repeat {
            let page = try await request("GET", path, query: query, as: Page<T>.self)
            query["pageToken"] = page.nextPageToken
            all += page.items ?? []
            syncToken = page.nextSyncToken
        } while query["pageToken"] != nil
        return (all, syncToken)
    }
}

private struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    let nextPageToken: String?
    let nextSyncToken: String?
}
