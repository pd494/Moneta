import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work"}"#)

@Suite(.serialized) struct EveryCalendarTests {
    let moneta: Moneta
    let cache = EventCache(LocalDatabase())
    let file = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path

    init() async throws {
        moneta = Moneta(backend: URL(string: "https://\(FakeServers.backend)")!, sessionFile: file)
        try await moneta.backend.store("mt_user")
        FakeServers.calls = []
    }

    func seed(_ id: String, syncToken: String?) async throws {
        let entry = try await cache.keep([work], account: "a1")[0]
        try await cache.keep(palette: ["11": decode(Palette.Swatch.self, ##"{"background":"#dc2127","foreground":"#1d1d1d"}"##)])
        _ = try await cache.save([decode([String: JSON].self, day(id))], in: entry, syncToken: syncToken, replacing: true)
    }

    var syncToken: String? {
        get async throws {
            var entry = work
            entry.account = "a1"
            return try await cache.syncToken(of: entry)
        }
    }

    @discardableResult func load() async throws -> LoadedCalendars {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        var loaded = try await cache.read()
        for try await arrival in moneta.events.everyCalendar(cachedIn: cache) { loaded.add(arrival) }
        let saved = try await cache.read()
        #expect(saved.events.map(\.id).sorted() == loaded.events.map(\.id).sorted())
        #expect(saved.calendars == loaded.calendars)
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
        try await seed("old", syncToken: nil)
        let loaded = try await load()
        #expect(Set(loaded.events.map(\.id)) == ["old", "h"])
        #expect(loaded.events.first { $0.id == "h" }?.color == "#dc2127")
        #expect(FakeServers.calls.filter { $0.contains("work/events") && $0.contains("pageToken") }.count == 2)
    }

    @Test func patchOnlyIncludesChangedTimeFields() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/settings/timezone": (200, #"{"id":"timezone","value":"America/New_York"}"#)
            case "/calendar/v3/users/me/settings/defaultEventLength": (200, #"{"id":"defaultEventLength","value":"60"}"#)
            default: FakeServers.backendReply(request)
            }
        }
        var series = try event(timed("2027-01-04 09:00"), timed("2027-01-04 09:30"))
        series.recurrence = ["RRULE:FREQ=DAILY"]
        var resize = EventEdit()
        resize.end = at("2027-01-04 10:00", newYork)
        let duration = try await moneta.events.eventFields(of: resize, current: series)
        #expect(Set(duration.keys) == ["end"])
        var offsetOnly = try event(#"{"dateTime":"2027-01-04T09:00:00-05:00"}"#, #"{"dateTime":"2027-01-04T09:30:00-05:00"}"#)
        let offsetResize = try await moneta.events.eventFields(of: resize, current: offsetOnly)
        #expect(Set(offsetResize.keys) == ["end"])
        var repeatEdit = EventEdit()
        repeatEdit.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=MO"]
        let pattern = try await moneta.events.eventFields(of: repeatEdit, current: series)
        #expect(Set(pattern.keys) == ["recurrence"])
        offsetOnly.recurrence = series.recurrence
        let offsetPattern = try await moneta.events.eventFields(of: repeatEdit, current: offsetOnly)
        #expect(Set(offsetPattern.keys) == ["recurrence"])
        repeatEdit.recurrence = ["RRULE:FREQ=WEEKLY;BYDAY=TU"]
        let moved = try await moneta.events.eventFields(of: repeatEdit, current: series)
        #expect(Set(moved.keys) == ["start", "end", "recurrence"])
    }

    func emailsSent(for event: String, _ write: () async throws -> Void) async throws -> [String] {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        FakeServers.sent = []
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/calendars/work/events/one":
                if request.httpMethod == "PATCH" { FakeServers.sent.append(FakeServers.body(of: request)) }
                return (200, event)
            case "/calendar/v3/users/me/settings/autoAddHangouts": return (200, #"{"id":"autoAddHangouts","value":"false"}"#)
            default: return FakeServers.backendReply(request)
            }
        }
        try await write()
        return FakeServers.calls.compactMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "sendUpdates" }?.value }
    }

    @Test(arguments: [(["sam@example.com"], "all"), ([], "none")])
    func onlyAnEditThatAddsAGuestSendsEmail(added: [String], updates: String) async throws {
        var edit = EventEdit()
        edit.title = "Plan"
        edit.invite(added)
        let single = #"{"id":"one","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#
        #expect(try await emailsSent(for: single) { _ = try await moneta.events.edit("one", in: "work", edit) } == [updates])
        let sent = try #require(FakeServers.sent.first)
        #expect(added.allSatisfy(sent.contains))
    }

    @Test func anAnswerIsSentWithOnlyYourOwnReply() async throws {
        let invite = #"{"id":"one","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"},"attendees":[{"email":"me@example.com","self":true,"responseStatus":"needsAction"},{"email":"jo@example.com","responseStatus":"accepted"}]}"#
        #expect(try await emailsSent(for: invite) { try await moneta.events.respond(to: "one", in: "work", .tentative, notify: .all) } == ["all"])
        let sent = try decode([String: JSON].self, try #require(FakeServers.sent.first))
        #expect(try text(sent["attendees"]) == #"[{"email":"me@example.com","responseStatus":"tentative","self":true}]"#)
        #expect(try text(sent["attendeesOmitted"]) == "true")
    }

    @Test func successiveWatchRegistrationsKeepAllAccessibleCalendars() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList":
                return (200, #"{"items":[{"id":"work","summary":"Work","selected":true},{"id":"home","summary":"Home","selected":false}]}"#)
            case "/v1/accounts/a1/watch":
                let ids = try? JSONDecoder().decode([String: [String]].self, from: Data(FakeServers.body(of: request).utf8))
                #expect(ids?["calendars"] == ["work", "home"])
                return (200, "{}")
            default: return FakeServers.backendReply(request)
            }
        }
        let updates = moneta.liveUpdates
        try await updates.register()
        try await updates.register()
        #expect(FakeServers.calls.filter { $0.hasSuffix("/watch") }.count == 2)
    }

    @MainActor @Test func navigationCoalescesAndForegroundResubscribesAfterDisconnect() async throws {
        let updates = CalendarRefresh()
        var refreshes = 0
        var subscriptions = 0
        for round in 0..<2 {
            try await updates.watch(subscribe: { receive, retry in
                subscriptions += 1
                #expect(refreshes == round * 2 + 1)
                try await receive(["type": .string("calendarsDirty")])
                #expect(refreshes == round * 2 + 2)
                let now = ContinuousClock.now
                #expect(!updates.needsRefresh(at: now))
                #expect(updates.needsRefresh(at: now + .seconds(60)))
                #expect(!updates.needsRefresh(at: now + .seconds(61)))
                retry(URLError(.networkConnectionLost), .seconds(1))
                #expect(updates.needsRefresh(at: now + .seconds(62)))
                #expect(!updates.needsRefresh(at: now + .seconds(63)))
            }) {
                refreshes += 1
            }
        }
        #expect(subscriptions == 2)
    }

    @MainActor @Test func foregroundRefreshReplacesCachedEventsBeforeAnySocketNotice() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"work","summary":"Work"}]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[{"id":"monthly","start":{"date":"2027-01-31"},"end":{"date":"2027-02-01"},"recurrence":["RRULE:FREQ=MONTHLY;BYMONTHDAY=31"]}]}"#)
            default: FakeServers.backendReply(request)
            }
        }
        try await seed("old", syncToken: nil)
        var cached = LoadedCalendars()
        do {
            try await CalendarRefresh().watch(moneta.events) {
                cached = try await self.load()
                throw CancellationError()
            }
        } catch is CancellationError {}
        #expect(cached.events.map(\.id) == ["monthly"])
        let occurrences = Occurrences(cached.events, zone: newYork)
        let march = DateInterval(start: at("2027-03-01", newYork), end: at("2027-04-01", newYork))
        #expect(occurrences.occurrences(in: march).map(\.start) == [at("2027-03-31", newYork)])
    }

    @Test func anEmptyCalendarListDropsEveryCachedCalendar() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            default: FakeServers.backendReply(request)
            }
        }
        try await seed("old", syncToken: "s1")
        let loaded = try await load()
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
        try await load()
        #expect(FakeServers.calls.filter { $0.contains("calendarList") }.count == 2)
    }

    func serveTwoAccounts(secondToken: Int = 200) {
        FakeServers.reply = { request in
            let second = request.value(forHTTPHeaderField: "Authorization") == "Bearer t2"
            return switch request.url!.path() {
            case "/v1/me":
                (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"},{"id":"g","kind":"github","email":"a","status":"active"},{"id":"a2","kind":"google","email":"d@e.f","status":"active"}]}"#)
            case "/v1/accounts/a2/token": (secondToken, #"{"accessToken":"t2","expiresAt":32503680000000}"#)
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"\#(second ? "job" : "work")","summary":"Main"}]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            case "/calendar/v3/calendars/work/events" where !second: (200, #"{"items":[\#(day("mine"))]}"#)
            case "/calendar/v3/calendars/job/events" where second: (200, #"{"items":[\#(day("theirs"))]}"#)
            case "/v1/accounts/a1/watch", "/v1/accounts/a2/watch": (200, "{}")
            default: FakeServers.backendReply(request)
            }
        }
    }

    @Test func everyGoogleAccountLoadsWithItsOwnToken() async throws {
        serveTwoAccounts()
        let loaded = try await load()
        #expect(loaded.calendars.map(\.account) == ["a1", "a2"])
        #expect(loaded.events.map(\.id) == ["mine", "theirs"])
        #expect(loaded.events.map(\.account) == ["a1", "a2"])
    }

    @Test func anAccountThatNeedsANewSignInKeepsItsEventsAndTheOthersLoad() async throws {
        serveTwoAccounts()
        try await load()
        serveTwoAccounts(secondToken: 409)
        try await moneta.backend.store("mt_user")
        #expect(try await load().events.map(\.id) == ["mine", "theirs"])
        #expect(await moneta.backend.session == "mt_user")
    }

    @Test func theOnlyGoogleAccountThatNeedsANewSignInSignsOut() async throws {
        FakeServers.reply = { request in
            request.url!.path() == "/v1/accounts/a1/token" ? (409, "") : FakeServers.backendReply(request)
        }
        await #expect(throws: HTTPError.self) { try await load() }
        #expect(await moneta.backend.session == nil)
    }

    @Test func aDeleteOnAnAccountThatWasRemovedFails() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        FakeServers.reply = { FakeServers.backendReply($0) }
        await #expect { try await moneta.events.on("removed").delete("e", in: "work") } throws: { !Events.gone($0) }
    }

    @Test func anUnlinkedAccountLeavesWithItsEvents() async throws {
        serveTwoAccounts()
        try await load()
        serveWork { _ in (200, #"{"items":[\#(day("mine"))]}"#) }
        try await moneta.backend.store("mt_user")
        let loaded = try await load()
        #expect(loaded.calendars.map(\.account) == ["a1"])
        #expect(loaded.events.map(\.id) == ["mine"])
    }

    @Test func liveUpdatesWatchEveryGoogleAccount() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        serveTwoAccounts()
        try await moneta.liveUpdates.register()
        #expect(FakeServers.calls.filter { $0.hasSuffix("/watch") }.count == 2)
        serveTwoAccounts(secondToken: 409)
        try await moneta.backend.store("mt_user")
        FakeServers.calls = []
        try await moneta.liveUpdates.register()
        #expect(FakeServers.calls.filter { $0.hasSuffix("/watch") }.count == 1)
    }

    func serveGoogleAndOutlook(token: @escaping @Sendable (_ account: String, _ body: String) -> (Int, String)) {
        let shared = #""iCalUID":"shared","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}"#
        let times = #""start":{"dateTime":"2027-01-01T00:00:00.0000000","timeZone":"UTC"},"end":{"dateTime":"2027-01-02T00:00:00.0000000","timeZone":"UTC"}"#
        FakeServers.reply = { request in
            let bearer = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let path = request.url!.path()
            return switch path {
            case "/v1/me":
                (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@example.com","status":"active"},{"id":"o1","kind":"microsoft","email":"b@example.com","status":"active"},{"id":"o2","kind":"microsoft","email":"c@example.com","status":"active"}]}"#)
            case "/v1/accounts/a1/watch", "/v1/accounts/o1/watch", "/v1/accounts/o2/watch": (200, "{}")
            case _ where path.hasPrefix("/v1/accounts/"): token(request.url!.pathComponents[3], FakeServers.body(of: request))
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"work","summary":"Work","accessRole":"owner"}]}"#)
            case "/calendar/v3/colors": (200, #"{"calendar":{},"event":{}}"#)
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[{"id":"mine",\#(shared)}]}"#)
            case _ where path.hasPrefix("/v1.0/") && !["Bearer o1", "Bearer o2"].contains(bearer): (401, "")
            case "/v1.0/me/calendars": (200, #"{"value":[{"id":"\#(bearer.suffix(2))-main","name":"Calendar","isDefaultCalendar":true,"canEdit":true}]}"#)
            case "/v1.0/me/calendars/o1-main/events" where bearer.hasSuffix("o1"):
                (200, #"{"value":[{"id":"copy","iCalUId":"shared","type":"singleInstance","isAllDay":true,\#(times)}]}"#)
            case "/v1.0/me/calendars/o2-main/events" where bearer.hasSuffix("o2"):
                (200, #"{"value":[{"id":"other","iCalUId":"other","type":"singleInstance","isAllDay":true,\#(times)}]}"#)
            default: (404, "")
            }
        }
    }

    @Test func everyOutlookAccountLoadsBesideGoogleAndASharedEventShowsOnce() async throws {
        serveGoogleAndOutlook { account, _ in (200, #"{"accessToken":"\#(account)","expiresAt":32503680000000}"#) }
        let loaded = try await load()
        #expect(loaded.calendars.map(\.id) == ["work", "o1-main", "o2-main"])
        #expect(loaded.events.map(\.id) == ["mine", "copy", "other"])
        #expect(loaded.events.map(\.account) == ["a1", "o1", "o2"])
        #expect(loaded.events(shownIn: ["work", "o1-main", "o2-main"]).map(\.id) == ["mine", "other"])
    }

    @Test func eachOutlookAccountRenewsItsOwnRejectedToken() async throws {
        serveGoogleAndOutlook { account, body in
            (200, #"{"accessToken":"\#(account == "o1" && !body.contains("stale") ? "stale" : account)","expiresAt":32503680000000}"#)
        }
        #expect(try await load().events.map(\.id) == ["mine", "copy", "other"])
        #expect(FakeServers.calls.filter { $0.hasSuffix("/accounts/o2/token") }.count == 1)
    }

    @Test(arguments: ["a1", "o1", "o2"]) func anAccountThatFailsLeavesTheOthersLoadedAndWatched(failing: String) async throws {
        serveGoogleAndOutlook { account, _ in
            account == failing ? (409, "") : (200, #"{"accessToken":"\#(account)","expiresAt":32503680000000}"#)
        }
        #expect(try await load().calendars.map(\.account) == ["a1", "o1", "o2"].filter { $0 != failing })
        #expect(await moneta.backend.session == "mt_user")
        FakeServers.calls = []
        URLProtocol.registerClass(FakeServers.self)
        defer { URLProtocol.unregisterClass(FakeServers.self) }
        try await moneta.liveUpdates.register()
        #expect(FakeServers.calls.filter { $0.hasSuffix("/watch") }.count == 2)
    }

    @Test func aChangeGoesToTheServiceOfItsAccount() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: file)
        }
        serveGoogleAndOutlook { account, _ in (200, #"{"accessToken":"\#(account)","expiresAt":32503680000000}"#) }
        await #expect(throws: HTTPError.self) { try await moneta.events.on("o2").delete("other", in: "o2-main") }
        #expect(FakeServers.calls.contains { $0.contains("graph.microsoft.com") })
        #expect(!FakeServers.calls.contains { $0.contains("googleapis.com") })
        await #expect { try await moneta.events.on("gone").delete("other", in: "o2-main") } throws: { ($0 as? HTTPError)?.status == 404 }
        #expect(!FakeServers.calls.contains { $0.contains("googleapis.com") })
    }

    func serveWork(colors: Int = 200, _ events: @escaping @Sendable (_ query: String) -> (Int, String)) {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, ##"{"items":[{"id":"work","summary":"Work","backgroundColor":"#111111"}]}"##)
            case "/calendar/v3/colors": (colors, ##"{"calendar":{},"event":{"11":{"background":"#dc2127","foreground":"#1d1d1d"}}}"##)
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
        #expect(try await syncToken == "s2")
        #expect(eventCalls.map { $0.contains("syncToken=s1") } == [false, true])
    }

    @Test func aLoadWithNoChangesReportsTheCalendarAsSynced() async throws {
        serveWork { _ in (200, #"{"items":[],"nextSyncToken":"s2"}"#) }
        try await seed("a", syncToken: "s1")
        URLProtocol.registerClass(FakeServers.self)
        defer { URLProtocol.unregisterClass(FakeServers.self) }
        var loaded = try await cache.read()
        var changed: [Bool] = []
        for try await arrival in moneta.events.everyCalendar(cachedIn: cache) { changed.append(loaded.add(arrival)) }
        #expect(changed == [false, true, false])
        #expect(try await syncToken == "s2")
        #expect(try await cache.read().events.map(\.id) == ["a"])
    }

    @Test func aChangeListInTwoPagesIsAppliedWithTheLastPagesToken() async throws {
        serveWork { query in
            query.contains("pageToken=two")
                ? (200, #"{"items":[{"id":"a","status":"cancelled"},\#(day("c"))],"nextSyncToken":"s2"}"#)
                : (200, #"{"items":[\#(day("b"))],"nextPageToken":"two"}"#)
        }
        try await seed("a", syncToken: "s1")
        #expect(Set(try await load().events.map(\.id)) == ["b", "c"])
        #expect(try await syncToken == "s2")
        #expect(eventCalls.map { $0.contains("syncToken=s1") } == [true, true])
    }

    @Test func aChangeListWhoseSecondPageFailsLeavesTheEventsAndTheToken() async throws {
        serveWork { query in
            query.contains("pageToken=two") ? (500, "") : (200, #"{"items":[{"id":"old","status":"cancelled"},\#(day("new"))],"nextPageToken":"two"}"#)
        }
        try await seed("old", syncToken: "s1")
        #expect(try await load().events.map(\.id) == ["old"])
        #expect(try await syncToken == "s1")
    }

    @Test(arguments: [400, 410]) func aRefusedTokenReloadsTheWholeCalendar(status: Int) async throws {
        serveWork { query in
            query.contains("syncToken")
                ? (status, #"{"error":{"message":"Sync token is no longer valid","errors":[{"reason":"fullSyncRequired"}]}}"#)
                : (200, #"{"items":[\#(day("fresh"))],"nextSyncToken":"s2"}"#)
        }
        try await seed("stale", syncToken: "s1")
        #expect(try await load().events.map(\.id) == ["fresh"])
        #expect(try await syncToken == "s2")
        #expect(eventCalls.count == 2)
    }

    @Test func aRefusedTokenKeepsTheEventsWhenTheReloadFails() async throws {
        serveWork { query in query.contains("syncToken") ? (410, "") : (500, "") }
        try await seed("stale", syncToken: "s1")
        #expect(try await load().events.map(\.id) == ["stale"])
        #expect(try await syncToken == "s1")
    }

    @Test func colorsThatFailToLoadAreFilledInByTheNextLoad() async throws {
        let events: @Sendable (String) -> (Int, String) = { query in
            (200, query.contains("syncToken") ? #"{"items":[],"nextSyncToken":"s2"}"# : #"{"items":[\#(day("a", color: "11"))],"nextSyncToken":"s1"}"#)
        }
        serveWork(colors: 500, events)
        #expect(try await load().events.map(\.color) == ["#111111"])
        serveWork(events)
        #expect(try await load().events.map(\.color) == ["#dc2127"])
    }
}

private func day(_ id: String, color: String? = nil) -> String {
    #"{"id":"\#(id)",\#(color.map { #""colorId":"\#($0)","# } ?? "")"start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}}"#
}

private final class FakeServers: URLProtocol {
    static let backend = "fake.moneta.example.com"
    nonisolated(unsafe) static var reply: @Sendable (URLRequest) -> (Int, String) = { _ in (404, "") }
    nonisolated(unsafe) static var calls: [String] = []
    nonisolated(unsafe) static var sent: [String] = []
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

    override class func canInit(with request: URLRequest) -> Bool { [backend, "www.googleapis.com", "graph.microsoft.com"].contains(request.url?.host()) }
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
