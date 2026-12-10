import Foundation

package actor Moneta {
    let backend: URL
    let sessionFile: String?
    var session: String?
    var tokens: [AccountKind: (value: String, expires: Date)] = [:]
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
        try await send(method, URL(string: base + path)!, query: query, bearer: accessToken(for: .google), provider: "Google", body: body, as: type)
    }

    func accessToken(for kind: AccountKind) async throws -> String {
        if let cached = tokens[kind], cached.expires > .now.addingTimeInterval(60) { return cached.value }
        guard let account = try await accounts().first(where: { $0.kind == kind }) else {
            throw HTTPError(404, "no \(kind.rawValue) account is linked")
        }
        let minted = try await backendSend("POST", "v1/accounts/\(account.id)/token", as: Minted.self)
        tokens[kind] = (minted.accessToken, Date(timeIntervalSince1970: minted.expiresAt / 1000))
        return minted.accessToken
    }

    func googleAccountID() async throws -> String {
        guard let account = try await accounts().first(where: { $0.kind == .google }) else { throw HTTPError(404, "no Google account is linked") }
        return account.id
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
