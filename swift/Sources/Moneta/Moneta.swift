import Foundation

package actor Moneta {
    let backend: URL
    let sessionFile: String?
    var session: String?
    var googleAccount: String?
    var googleToken: (value: String, expires: Date)?
    var contactsWarm = false

    package init(backend: URL, sessionFile: String? = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"]) {
        self.backend = backend
        self.sessionFile = sessionFile
        session = Self.storedSession(file: sessionFile)
    }

    func google<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil,
        base: String = "https://www.googleapis.com/calendar/v3/", as type: T.Type
    ) async throws -> T {
        if googleAccount == nil { googleAccount = try await accounts().first { $0.kind == .google }?.id }
        guard let account = googleAccount else { throw HTTPError(404, "no Google account is linked") }
        let bearer: String
        if let cached = googleToken, cached.expires > .now.addingTimeInterval(60) {
            bearer = cached.value
        } else {
            let minted = try await backendSend("POST", "v1/accounts/\(account)/token", as: Minted.self)
            googleToken = (minted.accessToken, Date(timeIntervalSince1970: minted.expiresAt / 1000))
            bearer = minted.accessToken
        }
        var url = URLComponents(string: base + path)!
        if !query.isEmpty { url.queryItems = (url.queryItems ?? []) + query.map { URLQueryItem(name: $0, value: $1) } }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return try await send(method, url.url!, bearer: bearer, body: body, as: type)
    }

    func google(_ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil) async throws {
        _ = try await google(method, path, query: query, body: body, as: JSON.self)
    }

    func googleList<T: Decodable>(_ path: String, query: [String: String] = [:], as type: T.Type) async throws -> [T] {
        var query = query
        var all: [T] = []
        repeat {
            let page = try await google("GET", path, query: query, as: Page<T>.self)
            all += page.items ?? []
            query["pageToken"] = page.nextPageToken
        } while query["pageToken"] != nil
        return all
    }

    nonisolated func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }
}

private struct Minted: Decodable {
    let accessToken: String
    let expiresAt: Double
}

private struct Page<Item: Decodable>: Decodable {
    let items: [Item]?
    let nextPageToken: String?
}
