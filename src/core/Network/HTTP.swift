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

struct NotedError: LocalizedError {
    let cause: any Error
    let errorDescription: String?
}

func savedError(_ error: any Error, _ note: String) -> any Error {
    if let http = error as? HTTPError {
        return HTTPError(http.status, http.message + "\n" + note, reason: http.reason, provider: http.provider)
    }
    return NotedError(cause: error, errorDescription: error.localizedDescription + "\n" + note)
}

func isSignedOut(_ error: any Error) -> Bool {
    if let noted = error as? NotedError { return isSignedOut(noted.cause) }
    return (error as? HTTPError).map { $0.status == 401 && $0.provider == nil } == true
}

func isOffline(_ error: any Error) -> Bool {
    if let noted = error as? NotedError { return isOffline(noted.cause) }
    return error is URLError
}

func isUnreachable(_ error: any Error) -> Bool {
    if let noted = error as? NotedError { return isUnreachable(noted.cause) }
    let codes: [URLError.Code] = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
        .internationalRoamingOff, .callIsActive, .cancelled,
    ]
    return (error as? URLError).map { codes.contains($0.code) } == true
}

func segment(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
}

package func printable(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 == "\t" || $0 == "\n" || $0.properties.generalCategory != .control }))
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

private let retryLimit = 6
private let longestRetryWait = 60
private let retryJitterMilliseconds = 1000

private struct BackendFailure: Decodable {
    let error: String
    let reason: String?
}

private struct GoogleFailure: Decodable {
    struct Detail: Decodable {
        let message: String
        let status: String?
        let errors: [Reason]?
    }

    struct Reason: Decodable {
        let reason: String
    }

    let error: Detail
}

private struct GraphFailure: Decodable {
    struct Detail: Decodable {
        let code: String
        let message: String
    }

    let error: Detail
}

private struct GitHubFailure: Decodable {
    struct Detail: Decodable {
        let message: String?
    }

    let message: String
    let errors: [Detail]?
}

private struct LinearFailure: Decodable {
    struct Detail: Decodable {
        let message: String
    }

    let errors: [Detail]
}

package func send<T: Decodable>(
    _ method: String, _ url: URL, query: [String: String] = [:], bearer: String?, provider: String? = nil, body: JSON? = nil,
    headers: [String: String] = [:], as type: T.Type
) async throws -> T {
    try requireSecure(url)
    var request = URLRequest(url: withQuery(url, query))
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
    request.setValue("moneta", forHTTPHeaderField: "User-Agent")
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
    }
    var attempt = 0
    while true {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request, delegate: KeepBearer())
        } catch URLError.networkConnectionLost where attempt == 0 {
            attempt += 1
            continue
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if (200..<300).contains(status) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(type, from: data.isEmpty ? Data("null".utf8) : data)
        }
        let error = failure(status, data, provider: provider)
        let retryAfter = http?.value(forHTTPHeaderField: "Retry-After")
        guard let wait = rateLimitWait(status, error.reason, attempt: attempt, retryAfter: retryAfter) else { throw error }
        try await Task.sleep(for: wait + .milliseconds(Int.random(in: 0..<retryJitterMilliseconds)))
        attempt += 1
    }
}

func withQuery(_ url: URL, _ query: [String: String]) -> URL {
    if query.isEmpty { return url }
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    components.queryItems = (components.queryItems ?? []) + query.map { URLQueryItem(name: $0, value: $1) }
    components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return components.url!
}

func failure(_ status: Int, _ data: Data, provider: String? = nil) -> HTTPError {
    let decoder = JSONDecoder()
    if let graph = try? decoder.decode(GraphFailure.self, from: data) {
        return HTTPError(status, graph.error.message, reason: graph.error.code, provider: provider)
    }
    if let google = try? decoder.decode(GoogleFailure.self, from: data) {
        let reason = google.error.errors?.first?.reason ?? google.error.status
        return HTTPError(status, google.error.message, reason: reason, provider: provider)
    }
    if let backend = try? decoder.decode(BackendFailure.self, from: data) {
        return HTTPError(status, backend.error, reason: backend.reason, provider: provider)
    }
    if let github = try? decoder.decode(GitHubFailure.self, from: data) {
        let reason = github.errors?.first?.message
        return HTTPError(status, github.message, reason: reason, provider: provider)
    }
    if let linear = try? decoder.decode(LinearFailure.self, from: data), let first = linear.errors.first {
        return HTTPError(status, first.message, provider: provider)
    }
    return HTTPError(status, String(decoding: data, as: UTF8.self), provider: provider)
}

func rateLimitWait(_ status: Int, _ reason: String?, attempt: Int, retryAfter: String? = nil) -> Duration? {
    let limited = status == 429 ? reason != "quotaExceeded" : status == 403 && ["rateLimitExceeded", "userRateLimitExceeded"].contains(reason)
    guard attempt < retryLimit, limited else { return nil }
    return .seconds(min(max(1 << attempt, retryAfter.flatMap { Int($0) } ?? 0), longestRetryWait))
}
