import Foundation

package struct HTTPError: LocalizedError {
    package let status: Int
    package let message: String

    package init(_ status: Int, _ message: String) {
        self.status = status
        self.message = message
    }

    package var errorDescription: String? {
        printable("\(status) \(message)")
    }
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

private struct BackendFailure: Decodable {
    let error: String
}

package func send<T: Decodable>(_ method: String, _ url: URL, bearer: String?, body: JSON? = nil, as type: T.Type) async throws -> T {
    try requireSecure(url)
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
    request.setValue("moneta", forHTTPHeaderField: "User-Agent")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
    }
    let (data, response) = try await URLSession.shared.data(for: request, delegate: KeepBearer())
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else { throw failure(status, data) }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(type, from: data.isEmpty ? Data("null".utf8) : data)
}

func failure(_ status: Int, _ data: Data) -> HTTPError {
    if let backend = try? JSONDecoder().decode(BackendFailure.self, from: data) {
        return HTTPError(status, backend.error)
    }
    return HTTPError(status, String(decoding: data, as: UTF8.self))
}
