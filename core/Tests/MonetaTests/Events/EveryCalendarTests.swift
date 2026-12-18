import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work"}"#)
private let home = try! decode(CalendarListEntry.self, #"{"id":"home","summary":"Home"}"#)

private func named(_ id: String, in calendar: CalendarListEntry = work) throws -> Event {
    try #require(Events.parsed(try decode([String: JSON].self, day(id)), in: calendar, colors: [:]))
}

@Test func aCalendarListReplacesTheCalendarsAndDropsTheMissingOnes() throws {
    var calendars: [CalendarListEntry] = []
    var events: [Event] = []
    let arrivals: [Events.Arrival] = [
        .calendars([work, home]), .events([try named("a"), try named("gone")], calendar: "work"),
        .events([try named("b", in: home)], calendar: "home"), .events([try named("a")], calendar: "work"),
    ]
    for arrival in arrivals { arrival.apply(to: &calendars, &events) }
    #expect(Set(events.map(\.id)) == ["a", "b"])
    Events.Arrival.calendars([home]).apply(to: &calendars, &events)
    #expect(calendars.map(\.name) == ["Home"])
    #expect(events.map(\.id) == ["b"])
}

@Suite(.serialized) struct EveryCalendarTests {
    let moneta: Moneta
    let file = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
    let cache: EventCache

    init() async throws {
        moneta = Moneta(backend: URL(string: "https://\(FakeServers.backend)")!, sessionFile: file)
        try await moneta.backend.store("mt_user")
        FakeServers.calls = []
        cache = try EventCache()
    }

    func seed(_ id: String, token: String?) async throws {
        try await cache.keep([work])
        _ = try await cache.save([try decode([String: JSON].self, day(id))], in: work, colors: [:], token: token, replacing: true)
    }

    @discardableResult func load() async throws -> (calendars: [CalendarListEntry], events: [Event]) {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        var loaded = try await cache.read()
        for try await arrival in moneta.events.everyCalendar(cachedIn: cache) { arrival.apply(to: &loaded.calendars, &loaded.events) }
        #expect(try await cache.read().events.map(\.id).sorted() == loaded.events.map(\.id).sorted())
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
        try await seed("old", token: nil)
        let loaded = try await load()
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
        try await seed("old", token: "t1")
        let loaded = try await load()
        #expect(loaded.calendars.isEmpty)
        #expect(loaded.events.isEmpty)
        #expect(try await cache.token(of: "work") == nil)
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
        try await load()
        #expect(FakeServers.calls.filter { $0.contains("calendarList") }.count == 2)
    }

    func serveWork(colors: Int = 200, _ events: @escaping @Sendable (_ query: String) -> (Int, String)) {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"work","summary":"Work"}]}"#)
            case "/calendar/v3/colors": (colors, #"{"calendar":{},"event":{}}"#)
            case "/calendar/v3/calendars/work/events": events(request.url!.query() ?? "")
            default: FakeServers.backendReply(request)
            }
        }
    }

    var eventCalls: [String] { FakeServers.calls.filter { $0.contains("work/events") } }

    @Test func theSecondLoadAsksOnlyForChangesAndAppliesThem() async throws {
        serveWork { query in
            query.contains("syncToken=s1")
                ? (200, #"{"items":[{"id":"a","status":"cancelled"},\#(day("c"))],"nextSyncToken":"s2"}"#)
                : (200, #"{"items":[\#(day("a")),\#(day("b"))],"nextSyncToken":"s1"}"#)
        }
        #expect(Set(try await load().events.map(\.id)) == ["a", "b"])
        #expect(Set(try await load().events.map(\.id)) == ["b", "c"])
        #expect(try await cache.token(of: "work") == "s2")
        #expect(eventCalls.map { $0.contains("syncToken=s1") } == [false, true])
    }

    @Test func aChangeListInTwoPagesIsAppliedWithTheLastPagesToken() async throws {
        serveWork { query in
            query.contains("pageToken=two")
                ? (200, #"{"items":[{"id":"a","status":"cancelled"},\#(day("c"))],"nextSyncToken":"s2"}"#)
                : (200, #"{"items":[\#(day("b"))],"nextPageToken":"two"}"#)
        }
        try await seed("a", token: "s1")
        #expect(Set(try await load().events.map(\.id)) == ["b", "c"])
        #expect(try await cache.token(of: "work") == "s2")
        #expect(eventCalls.map { $0.contains("syncToken=s1") } == [true, true])
    }

    @Test func aChangeListWhoseSecondPageFailsLeavesTheRowsAndTheToken() async throws {
        serveWork { query in
            query.contains("pageToken=two") ? (500, "") : (200, #"{"items":[{"id":"old","status":"cancelled"},\#(day("new"))],"nextPageToken":"two"}"#)
        }
        try await seed("old", token: "s1")
        #expect(try await load().events.map(\.id) == ["old"])
        #expect(try await cache.token(of: "work") == "s1")
    }

    @Test func anExpiredTokenReloadsTheWholeCalendar() async throws {
        serveWork { query in
            query.contains("syncToken")
                ? (410, #"{"error":{"message":"Sync token is no longer valid","errors":[{"reason":"fullSyncRequired"}]}}"#)
                : (200, #"{"items":[\#(day("fresh"))],"nextSyncToken":"s2"}"#)
        }
        try await seed("stale", token: "s1")
        #expect(try await load().events.map(\.id) == ["fresh"])
        #expect(try await cache.token(of: "work") == "s2")
        #expect(eventCalls.count == 2)
    }

    @Test func anExpiredTokenKeepsTheRowsAndTheTokenWhenTheReloadFails() async throws {
        serveWork { query in query.contains("syncToken") ? (410, "") : (500, "") }
        try await seed("stale", token: "s1")
        #expect(try await load().events.map(\.id) == ["stale"])
        #expect(try await cache.token(of: "work") == "s1")
    }

    @Test func aLoadWithoutThePaletteStoresTheEventsButNoToken() async throws {
        serveWork(colors: 500) { _ in (200, #"{"items":[\#(day("a", color: "11"))],"nextSyncToken":"s1"}"#) }
        #expect(try await load().events.map(\.id) == ["a"])
        #expect(try await cache.token(of: "work") == nil)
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
