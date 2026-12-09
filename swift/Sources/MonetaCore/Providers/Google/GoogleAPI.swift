import Foundation

struct GoogleAPI: Sendable {
    let base: URL
    let account: AccountID
    let tokens: AccessTokenCache
    let session: URLSession

    func send(_ method: String, _ path: [String], query: [URLQueryItem] = [], body: Data? = nil) async throws(ProviderError) -> Data {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var (data, response) = try await authorized(request)
        if response.statusCode == 401 {
            await tokens.forget(account)
            (data, response) = try await authorized(request)
        }
        guard (200..<300).contains(response.statusCode) else { throw failure(response, data) }
        return data
    }

    private func url(_ path: [String], _ query: [URLQueryItem]) -> URL {
        let url = path.reduce(base) { $0.appending(component: $1) }
        guard !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = query
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? url
    }

    private func authorized(_ request: URLRequest) async throws(ProviderError) -> (Data, HTTPURLResponse) {
        var request = request
        do {
            request.setValue("Bearer \(try await tokens.token(for: account).value)", forHTTPHeaderField: "Authorization")
        } catch {
            if case .backend(let message) = error { throw .transient(message) }
            throw .unauthorized(error)
        }
        let reply: (Data, URLResponse)
        do { reply = try await session.data(for: request) } catch { throw .transient(error.localizedDescription) }
        guard let response = reply.1 as? HTTPURLResponse else { throw .transient("Google sent no HTTP response.") }
        return (reply.0, response)
    }

    private func failure(_ response: HTTPURLResponse, _ data: Data) -> ProviderError {
        let detail = (try? JSONDecoder().decode(ErrorWire.self, from: data))?.error
        let message = detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
        let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        switch (response.statusCode, detail?.errors?.first?.reason) {
        case (401, _): return .unauthorized(.accountNeedsReauth(account))
        case (403, "rateLimitExceeded"), (403, "userRateLimitExceeded"), (429, _):
            return .transient("Google is limiting requests: \(message)", retryAfter: retryAfter)
        case (404, _): return .notFound
        case (409, _): return .alreadyExists
        case (410, _): return .gone
        case (500..., _): return .transient("Google failed: \(message)", retryAfter: retryAfter)
        default: return .rejected("Google rejected the request: \(message)")
        }
    }
}

private struct ErrorWire: Decodable {
    struct Detail: Decodable {
        struct Reason: Decodable { let reason: String? }
        let message: String?
        let errors: [Reason]?
    }

    let error: Detail
}
