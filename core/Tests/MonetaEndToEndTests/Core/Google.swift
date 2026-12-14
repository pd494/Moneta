import Foundation
import Testing

@testable import Moneta

typealias Object = [String: Any]

let hasSession = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"] != nil

let testCalendar = "c02b2cda2eb0eb7c6f918b8fd082d5464f21f7c4ecb163690d201fb3fbd156e6@group.calendar.google.com"

func request(_ method: String, _ url: URL, bearer: String?, body: String? = nil) async throws -> (status: Int, object: Object) {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.cachePolicy = .reloadIgnoringLocalCacheData
    if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
    if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
    }
    let (data, response) = try await URLSession.shared.data(for: request)
    let object = data.isEmpty ? [:] : (try JSONSerialization.jsonObject(with: data) as? Object) ?? [:]
    return ((response as? HTTPURLResponse)?.statusCode ?? 0, object)
}

func rejects<T>(_ status: Int, _ reason: String? = nil, _ run: () async throws -> T) async {
    await #expect {
        try await run()
    } throws: {
        ($0 as? HTTPError)?.status == status && (reason == nil || ($0 as? HTTPError)?.reason == reason)
    }
}

func accountID(_ kind: String, backend: URL, session: String) async throws -> String {
    let me = try await request("GET", backend.appending(path: "v1/me"), bearer: session).object
    let account = (me["accounts"] as? [Object] ?? []).first { $0["kind"] as? String == kind }
    return try #require(account?["id"] as? String)
}

func mint(_ kind: String) async throws -> String {
    let environment = ProcessInfo.processInfo.environment
    let backend = try #require(environment["MONETA_BACKEND"].flatMap { URL(string: $0) })
    let session = try #require(try Moneta.storedSession(file: environment["MONETA_SESSION_FILE"]))
    let account = try await accountID(kind, backend: backend, session: session)
    let minted = try await request("POST", backend.appending(path: "v1/accounts/\(account)/token"), bearer: session).object
    return try #require(minted["accessToken"] as? String)
}

actor Made {
    var ids: [String] = []

    func add(_ id: String) { ids.append(id) }
}

func hub(_ token: String, _ method: String, _ path: String, _ body: Object? = nil) async throws -> (status: Int, object: Object) {
    let text = try body.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
    return try await request(method, URL(string: "https://api.github.com/" + path)!, bearer: token, body: text)
}

func graph(_ token: String, _ query: String, _ variables: Object = [:]) async throws -> Object {
    let body = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
    let reply = try await request(
        "POST", URL(string: "https://api.linear.app/graphql")!, bearer: token, body: String(decoding: body, as: UTF8.self)
    ).object
    try #require(reply["errors"] == nil, "Linear answered \(reply["errors"] ?? "")")
    return try #require(reply["data"] as? Object)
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

    func call(
        _ method: String, _ path: String, body: String? = nil, base: String = "https://www.googleapis.com/calendar/v3/"
    ) async throws -> (status: Int, object: Object) {
        try await request(method, URL(string: base + path)!, bearer: token, body: body)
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

    func get(_ path: String, base: String = "https://www.googleapis.com/calendar/v3/") async throws -> Object {
        let reply = try await call("GET", path, base: base)
        try #require(reply.status == 200, "GET \(path) answered \(reply.status)")
        return reply.object
    }

    func eventPath(_ id: String? = nil, in calendar: String = testCalendar) -> String {
        "calendars/\(moneta.segment(calendar))/events" + (id.map { "/\(moneta.segment($0))" } ?? "")
    }

    func event(_ id: String, in calendar: String = testCalendar, zone: String? = nil) async throws -> Object {
        try await get(eventPath(id, in: calendar) + (zone.map { "?timeZone=\(moneta.segment($0))" } ?? ""))
    }

    func stable(_ id: String) async throws -> NSDictionary {
        stable(try await event(id))
    }

    func stable(_ object: Object) -> NSDictionary {
        var object = object
        for key in ["etag", "updated", "sequence"] { object[key] = nil }
        return NSDictionary(dictionary: object)
    }

    func scoped(_ body: (Made) async throws -> Void) async throws {
        let made = Made()
        func clean() async throws {
            try await Task {
                for id in await made.ids {
                    let status = try await call("DELETE", eventPath(id) + "?sendUpdates=none").status
                    #expect(status == 204 || status == 410, "DELETE \(id) answered \(status)")
                }
            }.value
        }
        do {
            try await body(made)
        } catch {
            try await clean()
            throw error
        }
        try await clean()
    }

    func create(_ made: Made, _ title: String, start: Date, _ edit: EventEdit = EventEdit()) async throws -> Event {
        var edit = edit
        edit.title = title
        edit.start = start
        let event = try await moneta.createEvent(in: testCalendar, edit)
        await made.add(event.id)
        return event
    }
}

func day(_ date: Date) -> Due {
    .day(Calendar.current.dateComponents([.year, .month, .day], from: date))
}
