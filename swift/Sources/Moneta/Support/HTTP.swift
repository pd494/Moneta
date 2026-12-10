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
        "\(provider.map { $0 + ": " } ?? "")\(status) \(reason.map { $0 + ": " } ?? "")\(message)"
    }
}

private final class KeepBearer: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var request = request
        if request.url?.host() == task.originalRequest?.url?.host() {
            request.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        }
        completionHandler(request)
    }
}

package func send<T: Decodable>(
    _ method: String, _ url: URL, query: [String: String] = [:], bearer: String, provider: String? = nil, body: JSON? = nil,
    as type: T.Type
) async throws -> T {
    var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    if !query.isEmpty {
        components.queryItems = (components.queryItems ?? []) + query.map { URLQueryItem(name: $0, value: $1) }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }
    var request = URLRequest(url: components.url!)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
    request.setValue("moneta", forHTTPHeaderField: "User-Agent")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
    }
    let (data, response) = try await URLSession.shared.data(for: request, delegate: KeepBearer())
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        let failure = try? JSONDecoder().decode(JSON.self, from: data)
        let detail = failure?["error"]
        throw HTTPError(
            status,
            detail?["message"]?.string ?? detail?.string ?? failure?["message"]?.string ?? failure?["errors"]?[0]?["message"]?.string
                ?? "unexpected response",
            reason: detail?["errors"]?[0]?["reason"]?.string ?? detail?["status"]?.string ?? failure?["reason"]?.string
                ?? (failure?["message"] == nil ? nil : failure?["errors"]?[0]?["message"]?.string),
            provider: provider
        )
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: data.isEmpty ? Data("null".utf8) : data)
}
