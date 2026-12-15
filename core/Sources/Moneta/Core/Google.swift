import Foundation

struct Google: Sendable {
    let backend: Backend

    @discardableResult
    func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil,
        base: String = "https://www.googleapis.com/calendar/v3/", as type: T.Type = JSON.self
    ) async throws -> T {
        guard let url = URL(string: base + path) else { throw HTTPError(400, "cannot build a Google URL from \(path)") }
        return try await send(method, url, query: query, bearer: backend.accessToken(for: .google), provider: "Google", body: body, as: type)
    }

    func list<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type) async throws -> [T] {
        var query = query
        var all: [T] = []
        repeat {
            let page = try await request("GET", path, query: query, as: Page<T>.self)
            all += page.items ?? []
            query["pageToken"] = page.nextPageToken
        } while query["pageToken"] != nil
        return all
    }
}

private struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    let nextPageToken: String?
}
