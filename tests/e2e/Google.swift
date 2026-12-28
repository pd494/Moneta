import Foundation
import Testing

@testable import Moneta

typealias Object = [String: Any]

private let noGuests: Comment = "Live tests never add guests"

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

actor Made {
    var events: [(id: String, calendar: String)] = []

    func add(_ id: String, in calendar: String = testCalendar) { events.append((id, calendar)) }
}

struct Google {
    let moneta: Moneta
    let token: String
    let backend: URL
    let session: String

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        backend = try #require(environment["MONETA_BACKEND"].flatMap { URL(string: $0) })
        moneta = Moneta(backend: backend)
        session = try #require(await moneta.backend.session)
        token = try await moneta.backend.accessToken(for: .google)
    }

    func call(
        _ method: String, _ path: String, body: String? = nil, base: String = "https://www.googleapis.com/calendar/v3/"
    ) async throws -> (status: Int, object: Object) {
        try #require(body?.contains(#""attendees""#) != true, noGuests)
        return try await request(method, URL(string: base + path)!, bearer: token, body: body)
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
        "calendars/\(segment(calendar))/events" + (id.map { "/\(segment($0))" } ?? "")
    }

    func event(_ id: String, in calendar: String = testCalendar, zone: String? = nil) async throws -> Object {
        try await get(eventPath(id, in: calendar) + (zone.map { "?timeZone=\(segment($0))" } ?? ""))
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
                for (id, calendar) in await made.events {
                    let status = try await call("DELETE", eventPath(id, in: calendar) + "?sendUpdates=none").status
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

    func create(_ made: Made, _ title: String, start: Date, in calendar: String = testCalendar, _ edit: EventEdit = EventEdit()) async throws -> Event {
        var edit = edit
        edit.title = title
        edit.start = start
        let event = try await createEvent(in: calendar, edit)
        await made.add(event.id, in: calendar)
        return event
    }

    func createEvent(in calendar: String, _ edit: EventEdit) async throws -> Event {
        try await moneta.events.create(in: calendar, withoutGuests(edit))
    }

    func editEvent(_ id: String, in calendar: String, scope: Scope = .this, _ edit: EventEdit) async throws -> Event {
        try await moneta.events.edit(id, in: calendar, scope: scope, withoutGuests(edit))
    }

    func quickAdd(_ text: String, in calendar: String, _ edit: EventEdit) async throws -> Event {
        try await moneta.events.quickAdd(text, in: calendar, withoutGuests(edit))
    }

    func importICS(_ text: String, into calendar: String) async throws -> [Event] {
        try #require(!text.contains("ATTENDEE"), noGuests)
        return try await moneta.events.importICS(text, into: calendar)
    }

    func withoutGuests(_ edit: EventEdit) throws -> EventEdit {
        try #require(edit.guests.isEmpty && edit.optionalGuests.isEmpty, noGuests)
        return edit
    }
}

func day(_ date: Date) -> Due {
    .day(Calendar.current.dateComponents([.year, .month, .day], from: date))
}
