import Foundation

package struct HTTPError: LocalizedError {
    package let status: Int
    package let reason: String?
    package let message: String
    package let provider: String?

    package init(_ status: Int, _ message: String, reason: String? = nil, provider: String? = nil) {
        self.status = status
        self.reason = reason
        self.message = message
        self.provider = provider
    }

    package var errorDescription: String? {
        printable("\(provider.map { $0 + ": " } ?? "")\(status) \(reason.map { $0 + ": " } ?? "")\(message)")
    }
}

package func printable(_ text: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in text.unicodeScalars where scalar == "\t" || scalar == "\n" || (scalar.value > 0x1F && scalar.value != 0x7F && !(0x80...0x9F).contains(scalar.value)) {
        scalars.append(scalar)
    }
    return String(scalars)
}

package func requireSecure(_ url: URL) throws {
    guard url.scheme == "https" || ["localhost", "127.0.0.1"].contains(url.host()) else {
        throw HTTPError(400, "refusing to send over http to \(url.host() ?? "an unknown host")")
    }
}

package func sameOrigin(_ first: URL?, _ second: URL?) -> Bool {
    first?.scheme == second?.scheme && first?.host() == second?.host() && first?.port == second?.port
}

private final class KeepBearer: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var request = request
        if sameOrigin(request.url, task.originalRequest?.url) {
            request.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        }
        completionHandler(request)
    }
}

package func send<T: Decodable>(
    _ method: String, _ url: URL, query: [String: String] = [:], bearer: String?, provider: String? = nil, body: JSON? = nil,
    as type: T.Type
) async throws -> T {
    try requireSecure(url)
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    if !query.isEmpty {
        components.queryItems = (components.queryItems ?? []) + query.map { URLQueryItem(name: $0, value: $1) }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
    var request = URLRequest(url: components.url!)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
    request.setValue("moneta", forHTTPHeaderField: "User-Agent")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
    }
    var attempt = 0
    while true {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: KeepBearer())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(type, from: data.isEmpty ? Data("null".utf8) : data)
        }
        let failure = try? JSONDecoder().decode(JSON.self, from: data)
        let detail = failure?["error"]
        let error = HTTPError(
            status,
            detail?["message"]?.string ?? detail?.string ?? failure?["message"]?.string ?? failure?["errors"]?[0]?["message"]?.string
                ?? "unexpected response",
            reason: detail?["errors"]?[0]?["reason"]?.string ?? detail?["status"]?.string ?? failure?["reason"]?.string
                ?? (failure?["message"] == nil ? nil : failure?["errors"]?[0]?["message"]?.string),
            provider: provider
        )
        guard let wait = rateLimitWait(status, error.reason, attempt: attempt, retryAfter: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")) else { throw error }
        try await Task.sleep(for: wait + .milliseconds(Int.random(in: 0..<1000)))
        attempt += 1
    }
}

func rateLimitWait(_ status: Int, _ reason: String?, attempt: Int, retryAfter: String? = nil) -> Duration? {
    let limited = status == 429 ? reason != "quotaExceeded" : status == 403 && ["rateLimitExceeded", "userRateLimitExceeded"].contains(reason)
    guard attempt < 6, limited else { return nil }
    return .seconds(min(max(1 << attempt, retryAfter.flatMap { Int($0) } ?? 0), 60))
}
