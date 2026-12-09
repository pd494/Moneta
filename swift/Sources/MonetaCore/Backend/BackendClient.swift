import Foundation

struct BackendClient: Sendable {
    let base: URL
    let vault: any SessionVault
    let session: URLSession

    init(base: URL, vault: any SessionVault, session: URLSession = .shared) {
        self.base = base
        self.vault = vault
        self.session = session
    }

    func signInURL(_ provider: SignInProvider, returning returnURL: URL) -> URL {
        var components = URLComponents(url: base.appending(path: "v1/oauth/\(provider.rawValue)/start"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "intent", value: "signin"), URLQueryItem(name: "return", value: returnURL.absoluteString)]
        return components.url!
    }

    func me() async throws(MonetaError) -> [Account] {
        let wire = try decode(MeWire.self, from: await send("GET", "v1/me"))
        return wire.accounts.map(\.account)
    }

    func linkURL(_ kind: AccountKind, returning returnURL: URL) async throws(MonetaError) -> URL {
        let data = try await send("POST", "v1/oauth/\(kind.rawValue)/link-ticket", body: ["return": returnURL.absoluteString])
        guard let url = URL(string: try decode(LinkTicketWire.self, from: data).url) else {
            throw .backend("The backend returned an unreadable link URL.")
        }
        return url
    }

    func unlink(_ account: AccountID) async throws(MonetaError) {
        _ = try await send("DELETE", "v1/accounts/\(account)", account: account)
    }

    func mintAccessToken(for account: AccountID) async throws(MonetaError) -> AccessToken {
        let wire = try decode(AccessTokenWire.self, from: await send("POST", "v1/accounts/\(account)/token", account: account))
        return AccessToken(value: wire.accessToken, expiresAt: Date(timeIntervalSince1970: wire.expiresAt / 1000))
    }

    func googleCalendarAPI() async throws(MonetaError) -> URL {
        let wire = try decode(ConfigWire.self, from: await send("GET", "v1/config"))
        guard let url = URL(string: wire.providers.google.calendarApi) else {
            throw .backend("The backend returned an unreadable calendar API URL.")
        }
        return url
    }

    static func failure(status: Int, body: Data, account: AccountID?) -> MonetaError {
        let wire = try? JSONDecoder().decode(ErrorWire.self, from: body)
        switch (status, account) {
        case (401, _): return .signedOut
        case (409, let account?) where wire?.reason == "needsReauth": return .accountNeedsReauth(account)
        case (404, let account?): return .accountNotFound(account)
        default: return .backend("\(status) \(wire?.error ?? "unexpected response")")
        }
    }

    private func send(
        _ method: String, _ path: String, body: [String: String]? = nil, account: AccountID? = nil
    ) async throws(MonetaError) -> Data {
        let (status, data) = try await exchange(method, path, body: body.flatMap { try? JSONEncoder().encode($0) })
        guard (200..<300).contains(status) else { throw Self.failure(status: status, body: data, account: account) }
        return data
    }

    func exchange(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil
    ) async throws(MonetaError) -> (status: Int, body: Data) {
        guard let token = try vault.load() else { throw .signedOut }
        let url = base.appending(path: path)
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
        request.httpMethod = method
        request.setValue("Bearer \(token.rawValue)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw .backend(error.localizedDescription) }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .backend("The backend sent no HTTP response.") }
        return (status, data)
    }

    private func decode<Wire: Decodable>(_ type: Wire.Type, from data: Data) throws(MonetaError) -> Wire {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw .backend("The backend sent an unreadable reply.") }
    }
}

private struct ErrorWire: Decodable {
    let error: String?
    let reason: String?
}

private struct MeWire: Decodable {
    let accounts: [AccountWire]
}

private struct AccountWire: Decodable {
    let id: AccountID
    let kind: AccountKind
    let email: EmailAddress
    let status: AccountStatus

    var account: Account { Account(id: id, kind: kind, email: email, status: status) }
}

private struct LinkTicketWire: Decodable {
    let url: String
}

private struct ConfigWire: Decodable {
    struct Providers: Decodable { let google: Google }
    struct Google: Decodable { let calendarApi: String }
    let providers: Providers
}

private struct AccessTokenWire: Decodable {
    let accessToken: String
    let expiresAt: Double
}
