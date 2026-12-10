import Foundation

package struct HTTPError: LocalizedError {
    package let status: Int
    package let reason: String?
    package let message: String

    package init(_ status: Int, _ message: String, reason: String? = nil) {
        self.status = status
        self.reason = reason
        self.message = message
    }

    package var errorDescription: String? { "\(status) \(reason.map { $0 + ": " } ?? "")\(message)" }
}

package func send<T: Decodable>(
    _ method: String, _ url: URL, bearer: String, body: JSON? = nil, as type: T.Type
) async throws -> T {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
        let failure = try? JSONDecoder().decode(JSON.self, from: data)
        let detail = failure?["error"]
        throw HTTPError(
            status,
            detail?["message"]?.string ?? detail?.string ?? "unexpected response",
            reason: detail?["errors"]?[0]?["reason"]?.string ?? detail?["status"]?.string ?? failure?["reason"]?.string
        )
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: data.isEmpty ? Data("null".utf8) : data)
}
