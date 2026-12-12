import Foundation
import Testing

@testable import Moneta

typealias Object = [String: Any]

let hasSession = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"] != nil

func request(_ method: String, _ url: URL, bearer: String, body: String? = nil) async throws -> (status: Int, object: Object) {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let object = data.isEmpty ? [:] : (try JSONSerialization.jsonObject(with: data) as? Object) ?? [:]
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, object)
}

struct Google {
    let moneta: Moneta
    let backend: URL
    let session: String

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        backend = try #require(environment["MONETA_BACKEND"].flatMap { URL(string: $0) })
        session = try #require(try Moneta.storedSession(file: environment["MONETA_SESSION_FILE"]))
        moneta = Moneta(backend: backend)
    }
}
