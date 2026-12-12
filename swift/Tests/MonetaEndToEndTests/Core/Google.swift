import Foundation
import Testing

@testable import Moneta

typealias Object = [String: Any]

let hasSession = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"] != nil

let testCalendar = "c02b2cda2eb0eb7c6f918b8fd082d5464f21f7c4ecb163690d201fb3fbd156e6@group.calendar.google.com"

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
    let token: String
    let backend: URL
    let session: String

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        backend = try #require(environment["MONETA_BACKEND"].flatMap { URL(string: $0) })
        session = try #require(try Moneta.storedSession(file: environment["MONETA_SESSION_FILE"]))
        moneta = Moneta(backend: backend)
        token = try await moneta.accessToken(for: .google)
    }

    func call(_ method: String, _ path: String, body: String? = nil) async throws -> (status: Int, object: Object) {
        try await request(method, URL(string: "https://www.googleapis.com/calendar/v3/" + path)!, bearer: token, body: body)
    }

    func items(_ path: String) async throws -> [Object] {
        var items: [Object] = []
        var page = try await get(path)
        while true {
            items += page["items"] as? [Object] ?? []
            guard let token = page["nextPageToken"] as? String else { return items }
            page = try await get(path + (path.contains("?") ? "&" : "?") + "pageToken=" + token)
        }
    }

    func get(_ path: String) async throws -> Object {
        let reply = try await call("GET", path)
        try #require(reply.status == 200, "GET \(path) answered \(reply.status)")
        return reply.object
    }
}
