import Foundation
import Testing

@testable import Moneta

@Suite(.serialized) struct EveryCalendarTests {
    let moneta: Moneta
    let file = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path

    init() async throws {
        moneta = Moneta(backend: URL(string: "https://\(FakeServers.backend)")!, sessionFile: file)
        try await moneta.backend.store("mt_user")
        FakeServers.calls = []
    }

    func load(into start: LoadedCalendars = LoadedCalendars()) async throws -> LoadedCalendars {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        var loaded = start
        for try await arrival in moneta.events.everyCalendar() { loaded.add(arrival) }
        return loaded
    }

    @Test func aCalendarWhosePagesFailTwiceKeepsItsCachedItemsAndTheOthersLoad() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, ##"{"items":[{"id":"work","summary":"Work","backgroundColor":"#111111"},{"id":"home","summary":"Home","backgroundColor":"#222222"}]}"##)
            case "/calendar/v3/colors": (500, "")
            case "/calendar/v3/calendars/work/events" where request.url!.query()?.contains("pageToken") == true: (500, "")
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[\#(day("fresh"))],"nextPageToken":"two"}"#)
            case "/calendar/v3/calendars/home/events": (200, #"{"items":[\#(day("h", color: "11"))]}"#)
            default: FakeServers.backendReply(request)
            }
        }
        var cached = LoadedCalendars()
        cached.add(.events([try decode(Event.self, day("old"))], calendar: "work"))
        let loaded = try await load(into: cached)
        #expect(Set(loaded.events.map(\.id)) == ["old", "h"])
        #expect(loaded.events.first { $0.id == "h" }?.color == "#222222")
        #expect(FakeServers.calls.filter { $0.contains("work/events") && $0.contains("pageToken") }.count == 2)
    }

    @Test func anEmptyCalendarListDropsEveryCachedCalendar() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            default: FakeServers.backendReply(request)
            }
        }
        var cached = LoadedCalendars()
        cached.add(.calendars([try decode(CalendarListEntry.self, #"{"id":"work","summary":"Work"}"#)]))
        cached.add(.events([try decode(Event.self, day("old"))], calendar: "work"))
        let loaded = try await load(into: cached)
        #expect(loaded.calendars.isEmpty)
        #expect(loaded.events.isEmpty)
    }

    @Test func aTokenGoogleRejectsIsMintedAgainOnce() async throws {
        FakeServers.reply = { request in
            let bearer = request.value(forHTTPHeaderField: "Authorization")
            return switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList" where bearer == "Bearer stale": (401, "")
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            case "/v1/accounts/a1/token":
                (200, #"{"accessToken":"\#(FakeServers.body(of: request).contains("stale") ? "new" : "stale")","expiresAt":32503680000000}"#)
            default: FakeServers.backendReply(request)
            }
        }
        _ = try await load()
        #expect(FakeServers.calls.filter { $0.contains("calendarList") }.count == 2)
    }
}

private func day(_ id: String, color: String? = nil) -> String {
    #"{"id":"\#(id)",\#(color.map { #""colorId":"\#($0)","# } ?? "")"start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#
}

private final class FakeServers: URLProtocol {
    static let backend = "fake.moneta.example.com"
    nonisolated(unsafe) static var reply: @Sendable (URLRequest) -> (Int, String) = { _ in (404, "") }
    nonisolated(unsafe) static var calls: [String] = []
    static let lock = NSLock()

    static func backendReply(_ request: URLRequest) -> (Int, String) {
        switch request.url!.path() {
        case "/v1/me": (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"}]}"#)
        case "/v1/accounts/a1/token": (200, #"{"accessToken":"t","expiresAt":32503680000000}"#)
        default: (404, "")
        }
    }

    static func body(of request: URLRequest) -> String {
        guard let stream = request.httpBodyStream else { return String(decoding: request.httpBody ?? Data(), as: UTF8.self) }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable, case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
        return String(decoding: data, as: UTF8.self)
    }

    override class func canInit(with request: URLRequest) -> Bool { [backend, "www.googleapis.com"].contains(request.url?.host()) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self.calls.append(request.url!.absoluteString) }
        let (status, body) = Self.reply(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
