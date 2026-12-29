import Foundation
import Testing

@testable import Moneta

private let work = try! decode(CalendarListEntry.self, #"{"id":"work","summary":"Work"}"#)

@Suite(.serialized, .fakeServers) struct EveryCalendarTests {
    let moneta: Moneta
    let cache = EventCache(LocalDatabase())

    init() async throws {
        moneta = Moneta(backend: URL(string: "https://\(FakeServers.backend)")!, sessionFile: FakeServers.sessionFile)
        try await moneta.backend.store("mt_user")
        FakeServers.calls = []
        FakeServers.sent = []
    }

    @Test(arguments: [(200, #"{"resourceName":"people/1","photos":[{"url":"https://lh3.googleusercontent.com/a/x=s100","default":true}]}"#, nil), (200, #"{"resourceName":"people/1"}"#, "me"), (403, "", "me")] as [(Int, String, String?)])
    func aGoogleAccountUsesItsSignInPictureUnlessItOnlyHasInitials(status: Int, person: String, expected: String?) async throws {
        FakeServers.reply = { request in
            switch (request.url!.host(), request.url!.path()) {
            case ("people.googleapis.com", _): (status, person)
            case ("openidconnect.googleapis.com", _): (200, #"{"sub":"1","picture":"https://lh3.googleusercontent.com/a/me=s96-c"}"#)
            case ("lh3.googleusercontent.com", "/a/me=s192-c"): (200, "me")
            default: FakeServers.backendReply(request)
            }
        }
        let account = Account(id: "a1", kind: .google, email: "a@b.c", status: .active)
        #expect(try await moneta.contacts.photo(of: account, size: 192) == expected.map { Data($0.utf8) })
    }

    @Test(arguments: [(200, "outlook"), (404, nil)] as [(Int, String?)]) func anOutlookAccountUsesItsPhotoWhenItHasOne(status: Int, expected: String?) async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/v1/me": (200, #"{"accounts":[{"id":"o1","kind":"microsoft","email":"d@e.f","status":"active"}]}"#)
            case "/v1/accounts/o1/token": (200, #"{"accessToken":"t","expiresAt":32503680000000}"#)
            case "/v1.0/me/photo/$value" where request.value(forHTTPHeaderField: "Authorization") == "Bearer t": (status, expected ?? "")
            default: (500, "")
            }
        }
        let account = Account(id: "o1", kind: .microsoft, email: "d@e.f", status: .active)
        #expect(try await moneta.contacts.photo(of: account, size: 192) == expected.map { Data($0.utf8) })
    }

    @Test func gitHubShowsWhatYouOpenedAsWellAsWhatYouAreAssigned() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/v1/me": return (200, #"{"accounts":[{"id":"g1","kind":"github","email":"me","status":"active"}]}"#)
            case "/v1/accounts/g1/token": return (200, #"{"accessToken":"t","expiresAt":32503680000000}"#)
            case "/search/issues":
                let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
                let terms = items.first { $0.name == "q" }!.value!
                guard items.contains(URLQueryItem(name: "advanced_search", value: "true")), terms.contains("author:@me"), terms.contains("is:open") else {
                    return (422, #"{"message":"Validation Failed"}"#)
                }
                let (number, kind) = terms.contains("is:pr") ? (80, "pull") : (12, "issues")
                let link = "https://github.com/example/app/\(kind)/\(number)"
                let pull = kind == "pull" ? #","pull_request":{"merged_at":null}"# : ""
                return (200, #"{"items":[{"number":\#(number),"title":"Mine","state":"open","html_url":"\#(link)","repository_url":"https://api.github.com/repos/example/app"\#(pull)}]}"#)
            default: return FakeServers.backendReply(request)
            }
        }
        #expect(try await moneta.issues.assigned(in: .github).map(\.id) == ["example/app#80", "example/app#12"])
    }

    func seed(_ id: String, syncToken: String?) async throws {
        let entry = try await cache.keep([work], account: "a1")[0]
        try await cache.keep(colors: ["11": "#dc2127"])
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
        FakeServers.reply = { request in
            switch request.url!.path() {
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

    @Test func anEditThatAlreadyMovedItsEventFinishesOnTheNewCalendar() async throws {
        FakeServers.reply = { request in
            guard request.url!.path() == "/calendar/v3/calendars/home/events/one" else { return FakeServers.backendReply(request) }
            if request.httpMethod == "PATCH" { FakeServers.sent.append(FakeServers.body(of: request)) }
            return (200, day("one"))
        }
        var edit = EventEdit()
        edit.title = "Plan"
        edit.calendar = "home"
        #expect(try await moneta.events.edit("one", in: "work", edit).calendar == "home")
        #expect(FakeServers.sent == [#"{"summary":"Plan"}"#])
    }

    @Test func aSplitThatCannotStartRemovesTheSeriesAnEarlierTryLeft() async throws {
        let instance = #"{"id":"s_3","recurringEventId":"s","start":\#(timed("2027-01-06 09:00")),"end":\#(timed("2027-01-06 09:30")),"originalStartTime":\#(timed("2027-01-06 09:00"))}"#
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/calendars/work/events/s_3": return (200, instance)
            case "/calendar/v3/calendars/work/events/s": return (403, "")
            case "/calendar/v3/calendars/work/events/tail": return (200, "")
            default: return FakeServers.backendReply(request)
            }
        }
        var edit = EventEdit()
        edit.id = "tail"
        await #expect(throws: HTTPError.self) { try await moneta.events.edit("s_3", in: "work", scope: .following, edit) }
        #expect(FakeServers.calls.contains { $0.contains("work/events/tail") })
    }

    @Test func aSplitThatCannotEndTheOldSeriesRemovesTheNewOne() async throws {
        let series = #"{"id":"s","iCalUID":"u","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#
        let instance = #"{"id":"s_3","recurringEventId":"s","start":\#(timed("2027-01-06 09:00")),"end":\#(timed("2027-01-06 09:30")),"originalStartTime":\#(timed("2027-01-06 09:00"))}"#
        FakeServers.reply = { request in
            let name = request.url!.lastPathComponent
            guard request.url!.path().hasPrefix("/calendar/v3/calendars/work/events") else { return FakeServers.backendReply(request) }
            if request.httpMethod != "GET" { FakeServers.sent.append(request.httpMethod! + " " + name) }
            switch (request.httpMethod!, name) {
            case ("PATCH", "s"): return (403, "")
            case (_, "s"): return (200, series)
            case (_, "s_3"): return (200, instance)
            case ("POST", _): return (200, #"{"id":"tail","start":\#(timed("2027-01-06 09:00")),"end":\#(timed("2027-01-06 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#)
            case ("DELETE", _): return (200, "")
            default: return (200, #"{"items":[]}"#)
            }
        }
        var edit = EventEdit()
        edit.id = "tail"
        edit.title = "Planning"
        await #expect(throws: HTTPError.self) { try await moneta.events.edit("s_3", in: "work", scope: .following, edit) }
        #expect(FakeServers.sent == ["POST events", "PATCH s", "DELETE tail"])
    }

    func splitCalls(cloneExists: Bool, occurrenceGone: Bool, seriesEnded: Bool) async throws -> [String] {
        let series = #"{"id":"s","iCalUID":"u","summary":"Standup","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#
        let instance = #"{"id":"s_3","recurringEventId":"s","start":\#(timed("2027-01-06 09:00")),"end":\#(timed("2027-01-06 09:30")),"originalStartTime":\#(timed("2027-01-06 09:00"))}"#
        let tail = #"{"id":"tail","summary":"Planning","start":\#(timed("2027-01-06 09:00")),"end":\#(timed("2027-01-06 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#
        FakeServers.sent = []
        FakeServers.reply = { request in
            let path = request.url!.path()
            if request.httpMethod != "GET", path.hasPrefix("/calendar") {
                FakeServers.sent.append(request.httpMethod! + " " + path.split(separator: "/").last!)
            }
            switch path {
            case "/calendar/v3/calendars/work/events" where request.httpMethod == "POST": return cloneExists ? (409, "") : (200, tail)
            case "/calendar/v3/calendars/work/events": return (200, #"{"items":[]}"#)
            case "/calendar/v3/calendars/work/events/s_3": return occurrenceGone ? (404, "") : (200, instance)
            case "/calendar/v3/calendars/work/events/s": return (200, seriesEnded ? series.replacing("DAILY", with: "DAILY;COUNT=2") : series)
            case "/calendar/v3/calendars/work/events/tail": return (200, tail)
            default: return FakeServers.backendReply(request)
            }
        }
        var edit = EventEdit()
        edit.id = "tail"
        edit.title = "Planning"
        let change = LoadedCalendars.Change(removed: [try decode(Event.self, series)], added: [try decode(Event.self, tail)])
        try await moneta.events.send(EventWrite(.edit("s_3", calendar: "work", scope: .following, edit), change: change))
        return FakeServers.sent
    }

    @Test func aSplitEndsTheOldSeriesLastAndCanBeSentAgain() async throws {
        #expect(try await splitCalls(cloneExists: false, occurrenceGone: false, seriesEnded: false) == ["POST events", "PATCH s"])
        try await moneta.backend.store("mt_user")
        #expect(try await splitCalls(cloneExists: true, occurrenceGone: false, seriesEnded: false) == ["POST events", "PATCH tail", "PATCH s"])
        try await moneta.backend.store("mt_user")
        #expect(try await splitCalls(cloneExists: true, occurrenceGone: true, seriesEnded: true) == [])
    }

    @Test func anUnfinishedSplitOfAnOccurrenceDeletedElsewhereRemovesTheNewSeries() async throws {
        await #expect(throws: HTTPError.self) { try await splitCalls(cloneExists: true, occurrenceGone: true, seriesEnded: false) }
        #expect(FakeServers.sent == ["DELETE tail"])
    }

    private func sendWithZoom(zoom: Int = 201, first: Int = 200, times: Int = 1) async throws -> [Bool?] {
        let id = UUID().uuidString
        let made = #"{"id":"\#(id)","summary":"Tea","start":\#(timed("2027-01-04 10:00")),"end":\#(timed("2027-01-04 10:30"))}"#
        FakeServers.reply = { request in
            let path = request.url!.path()
            switch (request.url!.host(), path) {
            case (_, "/v1/me"): return (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"},{"id":"z1","kind":"zoom","email":"a@b.c","status":"active"}]}"#)
            case (_, "/calendar/v3/users/me/settings/defaultEventLength"): return (200, #"{"id":"defaultEventLength","value":"60"}"#)
            case (_, "/v1/accounts/z1/token"): return (200, #"{"accessToken":"t","expiresAt":32503680000000}"#)
            case ("api.zoom.us", _):
                FakeServers.sent.append(request.httpMethod! + " " + path)
                return request.httpMethod == "POST" ? (zoom, #"{"id":9,"join_url":"https://zoom.us/j/9"}"#) : (204, "")
            case (_, "/calendar/v3/calendars/work/events"):
                FakeServers.sent.append("event")
                return (FakeServers.sent.count { $0 == "event" } == 1 ? first : 200, made)
            default: return FakeServers.backendReply(request)
            }
        }
        var edit = EventEdit()
        (edit.id, edit.title, edit.zoom) = (id, "Tea", true)
        (edit.start, edit.end) = (at("2027-01-04 10:00", newYork), at("2027-01-04 10:30", newYork))
        let write = EventWrite(.create(edit, calendar: "work"), change: LoadedCalendars.Change(removed: [], added: [try decode(Event.self, made)]))
        var answers: [Bool?] = []
        for _ in 0..<times { answers.append(try? await moneta.events.send(write)) }
        return answers
    }

    @Test func anEventIsSavedEvenWhenZoomFails() async throws {
        #expect(try await sendWithZoom(zoom: 400) == [false])
        #expect(FakeServers.sent == ["POST /v2/users/me/meetings", "event"])
    }

    @Test func aRefusedEventTakesItsZoomMeetingWithIt() async throws {
        #expect(try await sendWithZoom(first: 400) == [nil])
        #expect(FakeServers.sent == ["POST /v2/users/me/meetings", "event", "DELETE /v2/meetings/9"])
    }

    @Test func anEventSentAgainKeepsItsZoomMeeting() async throws {
        #expect(try await sendWithZoom(first: 503, times: 2) == [nil, true])
        #expect(FakeServers.sent.count { $0.hasPrefix("POST") } == 1 && !FakeServers.sent.contains { $0.hasPrefix("DELETE") })
    }

    @Test func aSeriesThatAlreadyMovedIsNotMovedAgain() async throws {
        func series(_ day: String) -> String {
            #"{"id":"s","start":\#(timed(day + " 09:00")),"end":\#(timed(day + " 09:30")),"recurrence":["RRULE:FREQ=DAILY"]}"#
        }
        let moved = series("2027-01-05")
        FakeServers.reply = { request in
            request.url!.path() == "/calendar/v3/calendars/work/events/s" && request.httpMethod == "GET" ? (200, moved) : FakeServers.backendReply(request)
        }
        var edit = EventEdit()
        edit.start = at("2027-01-06 09:00", newYork)
        let change = LoadedCalendars.Change(removed: [try decode(Event.self, series("2027-01-04"))], added: [try decode(Event.self, moved)])
        try await moneta.events.send(EventWrite(.edit("s_2", calendar: "work", scope: .all, edit), change: change))
        #expect(!FakeServers.calls.contains { $0.contains("s_2") })
    }

    @Test(arguments: [
        (Scope.this, ["two declined"]),
        (.following, ["series declined", "one accepted"]),
        (.all, ["series declined"]),
    ])
    func anAnswerToARepeatingInviteChangesOneFollowingOrAllEvents(scope: Scope, saved: [String]) async throws {
        func invite(_ id: String, _ day: String, _ fields: String) -> String {
            #"{"id":"\#(id)","iCalUID":"uid","start":{"date":"\#(day)"},"end":{"date":"\#(day)"},"attendees":[{"email":"me@example.com","self":true,"responseStatus":"accepted"},{"email":"jo@example.com"}],\#(fields)}"#
        }
        let series = invite("series", "2027-01-04", #""recurrence":["RRULE:FREQ=WEEKLY"]"#)
        let one = invite("one", "2027-01-04", #""recurringEventId":"series","originalStartTime":{"date":"2027-01-04"}"#)
        let two = invite("two", "2027-01-11", #""recurringEventId":"series","originalStartTime":{"date":"2027-01-11"}"#)
        FakeServers.reply = { request in
            let path = request.url!.path()
            if request.httpMethod == "PATCH" {
                let answer = try? decode([String: JSON].self, FakeServers.body(of: request))["attendees"]?[0]?["responseStatus"]?.string
                FakeServers.sent.append("\(request.url!.lastPathComponent) \(answer ?? "")")
            }
            return switch path {
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[\#(series)]}"#)
            case "/calendar/v3/calendars/work/events/series": (200, series)
            case "/calendar/v3/calendars/work/events/series/instances": (200, #"{"items":[\#(one),\#(two)]}"#)
            case "/calendar/v3/calendars/work/events/one": (200, one)
            case "/calendar/v3/calendars/work/events/two": (200, two)
            default: FakeServers.backendReply(request)
            }
        }
        try await moneta.events.respond(to: "two", in: "work", scope: scope, .declined)
        #expect(FakeServers.sent == saved)
    }

    @Test func declinedEventsAreHiddenFromListUnlessAsked() async throws {
        func invite(_ id: String, _ answer: String) -> String {
            #"{"id":"\#(id)","start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"},"attendees":[{"email":"me@example.com","self":true,"responseStatus":"\#(answer)"}]}"#
        }
        let items = #"{"items":[\#(invite("declined", "declined")),\#(invite("kept", "accepted"))]}"#
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/calendars/work/events": (200, items)
            default: FakeServers.backendReply(request)
            }
        }
        #expect(try await moneta.events.list(in: ["work"], showDeclined: false).map(\.id) == ["kept"])
        #expect(try await moneta.events.list(in: ["work"]).map(\.id) == ["declined", "kept"])
    }

    @Test func successiveWatchRegistrationsKeepAllAccessibleCalendars() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList":
                return (200, #"{"items":[{"id":"work","summary":"Work","selected":true},{"id":"home","summary":"Home","selected":false}]}"#)
            case "/v1/accounts/a1/watch":
                let ids = try? decode([String: [String]].self, FakeServers.body(of: request))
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
            try await CalendarRefresh().watch(moneta.events, todos: {}) {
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

    @Test func theOnlyGoogleAccountOfAnApplePersonCanExpireWithoutSigningOut() async throws {
        FakeServers.reply = { request in
            switch request.url!.path() {
            case "/v1/me":
                (200, #"{"accounts":[{"id":"apple","kind":"apple","email":"","status":"active"},{"id":"a1","kind":"google","email":"a@b.c","status":"active"}]}"#)
            case "/v1/accounts/a1/token": (409, "")
            default: FakeServers.backendReply(request)
            }
        }
        await #expect(throws: HTTPError.self) { try await load() }
        #expect(await moneta.backend.session == "mt_user")
    }

    @Test func liveUpdatesAndTodosGoOnWithoutACalendarAccount() async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer { URLProtocol.unregisterClass(FakeServers.self) }
        FakeServers.reply = { _ in (200, #"{"identity":"apple:001.abc","accounts":[{"id":"apple","kind":"apple","email":"","status":"active"}]}"#) }
        try await moneta.liveUpdates.register()
        #expect(await moneta.backend.appleUser == "001.abc")
        #expect(try await moneta.timeBlocking.blocks(of: [Todo(id: "t", title: "Plan")]).isEmpty)
    }

    @Test func aDeleteOnAnAccountThatWasRemovedFails() async throws {
        FakeServers.reply = { FakeServers.backendReply($0) }
        await #expect { try await moneta.events.on("removed").delete("e", in: "work") } throws: { !Events.gone($0) }
    }

    @Test func theLastUnlinkedAccountLeavesWithItsEvents() async throws {
        serveTwoAccounts()
        try await load()
        FakeServers.reply = { request in
            request.url!.path() == "/v1/me" ? (200, #"{"accounts":[]}"#) : FakeServers.backendReply(request)
        }
        try await moneta.backend.store("mt_user")
        await #expect(throws: HTTPError.self) { try await load() }
        serveTwoAccounts(secondToken: 409)
        try await moneta.backend.store("mt_user")
        #expect(try await load().events.map(\.id) == ["mine"])
    }

    @Test func aToDosBlocksAreFoundOnEveryAccount() async throws {
        FakeServers.reply = { request in
            let second = request.value(forHTTPHeaderField: "Authorization") == "Bearer t2"
            let block = { (id: String) in #"{"items":[{"id":"\#(id)","start":{"date":"2027-01-31"},"end":{"date":"2027-02-01"},"extendedProperties":{"shared":{"monetaTodo":"t"}}}]}"# }
            return switch request.url!.path() {
            case "/v1/me":
                (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"},{"id":"a2","kind":"google","email":"d@e.f","status":"active"}]}"#)
            case "/v1/accounts/a2/token": (200, #"{"accessToken":"t2","expiresAt":32503680000000}"#)
            case "/calendar/v3/users/me/calendarList":
                (200, #"{"items":[{"id":"shared","summary":"Team","accessRole":"writer"},{"id":"\#(second ? "job" : "work")","summary":"Main","accessRole":"owner"}]}"#)
            case "/calendar/v3/users/me/settings/timezone": (200, #"{"id":"timezone","value":"America/New_York"}"#)
            case "/calendar/v3/calendars/work/events" where !second: (200, block("mine"))
            case "/calendar/v3/calendars/job/events" where second: (200, block("theirs"))
            case "/calendar/v3/calendars/shared/events" where !second: (200, block("team"))
            default: FakeServers.backendReply(request)
            }
        }
        let blocks = try await moneta.timeBlocking.blocks(of: [Todo(id: "t", title: "Plan")])
        #expect(Set(blocks.map { "\($0.id) \($0.account ?? "")" }) == ["mine a1", "team a1", "theirs a2"])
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

    @Test func reopeningARepeatingTodoLeavesItsEarlierBlocksDone() async throws {
        let time = #""start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"},"extendedProperties":{"shared":{"monetaTodo":"t1","monetaBlock":"1","monetaDone":"true"}}"#
        FakeServers.reply = { request in
            let path = request.url!.path()
            if request.httpMethod == "PATCH" {
                let id = request.url!.lastPathComponent
                FakeServers.lock.withLock { FakeServers.sent.append(id) }
                return (200, #"{"id":"\#(id)",\#(time)}"#)
            }
            return switch path {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"work","summary":"Work","accessRole":"owner"}]}"#)
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[{"id":"earlier",\#(time)},{"id":"today",\#(time)}]}"#)
            default: FakeServers.backendReply(request)
            }
        }
        var todo = Todo(title: "Water the plants")
        todo.id = "t1"
        try await moneta.todos.timeBlocking.markBlocks(todo, done: false, only: ["today"])
        #expect(FakeServers.sent == ["today"])
        FakeServers.sent = []
        try await moneta.todos.timeBlocking.markBlocks(todo, done: false)
        #expect(Set(FakeServers.sent) == ["earlier", "today"])
    }

    @Test func finishingARepeatingTodoLeavesItsSeriesOpen() async throws {
        let shared = #""extendedProperties":{"shared":{"monetaTodo":"t1","monetaBlock":"1"}}"#
        let time = #""start":{"date":"2027-01-01"},"end":{"date":"2027-01-02"}"#
        FakeServers.reply = { request in
            if request.httpMethod == "PATCH" {
                let id = request.url!.lastPathComponent
                FakeServers.lock.withLock { FakeServers.sent.append(id) }
                return (200, #"{"id":"\#(id)",\#(time)}"#)
            }
            return switch request.url!.path() {
            case "/calendar/v3/users/me/calendarList": (200, #"{"items":[{"id":"work","summary":"Work","accessRole":"owner"}]}"#)
            case "/calendar/v3/calendars/work/events": (200, #"{"items":[{"id":"weekly","recurrence":["RRULE:FREQ=WEEKLY"],\#(shared),\#(time)},{"id":"once",\#(shared),\#(time)}]}"#)
            default: FakeServers.backendReply(request)
            }
        }
        var todo = Todo(title: "Water the plants")
        todo.id = "t1"
        todo.repeat = Repeat(rule: "FREQ=WEEKLY")
        try await moneta.todos.timeBlocking.markBlocks(todo, done: true)
        #expect(FakeServers.sent == ["once"])
    }

    @Test func aBlockChangeSavedByAnEarlierVersionStillReads() throws {
        let saved = try JSONEncoder().encode(TodoWrite.Effect.markBlocks(Todo(title: "Milk"), done: true))
        #expect(!String(decoding: saved, as: UTF8.self).contains("only"))
        guard case .markBlocks(_, true, nil) = try JSONDecoder().decode(TodoWrite.Effect.self, from: saved) else {
            Issue.record("The saved change was read differently.")
            return
        }
    }

    @Test func aChangeGoesToTheServiceOfItsAccount() async throws {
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

private struct FakeServersTrait: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        URLProtocol.registerClass(FakeServers.self)
        defer {
            URLProtocol.unregisterClass(FakeServers.self)
            try? FileManager.default.removeItem(atPath: FakeServers.sessionFile)
        }
        try await function()
    }
}

extension Trait where Self == FakeServersTrait {
    fileprivate static var fakeServers: Self { Self() }
}

func sentData(of request: URLRequest) -> Data {
    guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable, case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(buffer, count: count) }
    return data
}

private final class FakeServers: URLProtocol {
    static let backend = "fake.moneta.example.com"
    static let sessionFile = FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
    nonisolated(unsafe) static var reply: @Sendable (URLRequest) -> (Int, String) = { _ in (404, "") }
    nonisolated(unsafe) static var calls: [String] = []
    nonisolated(unsafe) static var sent: [String] = []
    static let lock = NSLock()

    static func backendReply(_ request: URLRequest) -> (Int, String) {
        switch request.url!.path() {
        case "/v1/me": (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"}]}"#)
        case "/calendar/v3/users/me/settings/timezone": (200, #"{"id":"timezone","value":"America/New_York"}"#)
        case "/v1/accounts/a1/token": (200, #"{"accessToken":"t","expiresAt":32503680000000}"#)
        default: (404, "")
        }
    }

    static func body(of request: URLRequest) -> String { String(decoding: sentData(of: request), as: UTF8.self) }

    override class func canInit(with request: URLRequest) -> Bool { [backend, "www.googleapis.com", "api.zoom.us", "api.github.com", "graph.microsoft.com", "people.googleapis.com", "openidconnect.googleapis.com", "lh3.googleusercontent.com"].contains(request.url?.host()) }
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
