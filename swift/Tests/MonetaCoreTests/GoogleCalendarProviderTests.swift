import Foundation
@testable import MonetaCore
import Synchronization
import Testing

final class MintCount: Sendable {
    private let value = Mutex(0)

    func next() -> Int { value.withLock { $0 += 1; return $0 } }
}

extension GoogleFixture {
    static let series = EventID("7qhq3pf6gvf1fiv1lcp2grrpcg")!
    static let address = EventAddress(calendar: calendar, event: EventID("0g4q8ojp5u1n0b9c2d3e4f5g6h")!)

    static func provider(_ stub: StubBackend, mints: MintCount = MintCount()) -> GoogleCalendarProvider {
        let tokens = AccessTokenCache { _ in AccessToken(value: "token-\(mints.next())", expiresAt: .distantFuture) }
        return GoogleCalendarProvider(account: account, base: stub.base.appending(path: "calendar/v3"), tokens: tokens, session: stub.session)
    }

    static func text(_ name: String) -> String { String(decoding: (try? data(name)) ?? Data(), as: UTF8.self) }

    static func error(_ status: Int, _ reason: String, _ message: String) -> String {
        #"{"error":{"code":\#(status),"message":"\#(message)","errors":[{"domain":"global","reason":"\#(reason)","message":"\#(message)"}]}}"#
    }

    static func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    }

    static func path(_ request: RecordedRequest) -> String { request.url.path(percentEncoded: false) }
}

struct GoogleCalendarProviderTests {
    typealias Fixture = GoogleFixture

    @Test func `a first pull follows every page and keeps the sync token`() async throws {
        let stub = StubBackend { request in
            Fixture.query(request.url)["pageToken"] == "p2"
                ? (200, Fixture.text("events-recurring-page"))
                : (200, #"{"items":[\#(Fixture.text("event-timed"))],"nextPageToken":"p2"}"#)
        }

        let changes = try await Fixture.provider(stub).changes(in: Fixture.calendar, after: nil)

        #expect(changes.changes.count == 5)
        #expect(changes.cursor == SyncCursor(rawValue: "CPDAlvWDx70CEPDAlvWDx70CGAU="))
        #expect(changes.isFullResync)
        let first = ["showDeleted": "true", "singleEvents": "false", "maxResults": "2500"]
        #expect(stub.requests.map { Fixture.query($0.url) } == [first, first.merging(["pageToken": "p2"]) { $1 }])
        #expect(stub.requests.allSatisfy { Fixture.path($0) == "/calendar/v3/calendars/ada@example.com/events" })
    }

    @Test func `a later pull sends the sync token with its plus sign escaped`() async throws {
        let stub = StubBackend { _ in (200, #"{"items":[],"nextSyncToken":"next"}"#) }

        let changes = try await Fixture.provider(stub).changes(in: Fixture.calendar, after: SyncCursor(rawValue: "a+b/c="))

        #expect(!changes.isFullResync && changes.cursor == SyncCursor(rawValue: "next"))
        let request = try #require(stub.requests.first)
        #expect(Fixture.query(request.url)["syncToken"] == "a+b/c=")
        #expect(request.url.query()?.contains("a%2Bb") == true)
    }

    @Test func `an expired sync token asks for a full pull`() async throws {
        let stub = StubBackend { _ in (410, Fixture.error(410, "fullSyncRequired", "Sync token is no longer valid.")) }

        await #expect(throws: ProviderError.cursorExpired) {
            try await Fixture.provider(stub).changes(in: Fixture.calendar, after: SyncCursor(rawValue: "old"))
        }
    }

    @Test func `the calendar list follows pages and asks for hidden calendars`() async throws {
        let stub = StubBackend { request in
            Fixture.query(request.url)["pageToken"] == "c2" ? (200, Fixture.text("calendar-list")) : (200, #"{"items":[],"nextPageToken":"c2"}"#)
        }

        let calendars = try await Fixture.provider(stub).calendars()

        #expect(calendars.count == 3)
        #expect(stub.requests.allSatisfy { Fixture.path($0) == "/calendar/v3/users/me/calendarList" && Fixture.query($0.url)["showHidden"] == "true" })
    }

    struct Failure: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let status: Int
        let reason: String
        let retryAfter: String?
        let expected: ProviderError
    }

    static let failures = [
        Failure(testDescription: "a rate limit", status: 403, reason: "rateLimitExceeded", retryAfter: "7",
                expected: .transient("Google is limiting requests: Nope", retryAfter: 7)),
        Failure(testDescription: "a user rate limit", status: 403, reason: "userRateLimitExceeded", retryAfter: nil,
                expected: .transient("Google is limiting requests: Nope")),
        Failure(testDescription: "too many requests", status: 429, reason: "rateLimitExceeded", retryAfter: "30",
                expected: .transient("Google is limiting requests: Nope", retryAfter: 30)),
        Failure(testDescription: "a server error", status: 503, reason: "backendError", retryAfter: nil, expected: .transient("Google failed: Nope")),
        Failure(testDescription: "a forbidden change", status: 403, reason: "forbidden", retryAfter: nil,
                expected: .rejected("Google rejected the request: Nope")),
        Failure(testDescription: "an invalid change", status: 400, reason: "invalid", retryAfter: nil,
                expected: .rejected("Google rejected the request: Nope")),
        Failure(testDescription: "a missing event", status: 404, reason: "notFound", retryAfter: nil, expected: .notFound),
        Failure(testDescription: "a deleted event", status: 410, reason: "deleted", retryAfter: nil, expected: .gone),
    ]

    @Test(arguments: failures)
    func `each Google failure maps to a provider error`(failure: Failure) async throws {
        let stub = StubBackend(headers: { _ in failure.retryAfter.map { ["Retry-After": $0] } ?? [:] }) { _ in
            (failure.status, Fixture.error(failure.status, failure.reason, "Nope"))
        }

        await #expect(throws: failure.expected) {
            try await Fixture.provider(stub).perform(.delete(Fixture.address, notify: .none))
        }
    }

    @Test func `a rejected token is minted again once and the request retried`() async throws {
        let stub = StubBackend { request in
            request.authorization == "Bearer token-1" ? (401, Fixture.error(401, "authError", "Invalid Credentials")) : (204, "")
        }

        let outcome = try await Fixture.provider(stub).perform(.delete(Fixture.address, notify: .none))

        guard case .removed(let id) = outcome else { Issue.record("expected a removal, got \(outcome)"); return }
        #expect(id == Fixture.address.event)
        #expect(stub.requests.map(\.authorization) == ["Bearer token-1", "Bearer token-2"])
    }

    @Test func `a second rejected token needs the account to sign in again`() async throws {
        let stub = StubBackend { _ in (401, Fixture.error(401, "authError", "Invalid Credentials")) }

        await #expect(throws: ProviderError.unauthorized(.accountNeedsReauth(Fixture.account))) {
            try await Fixture.provider(stub).perform(.delete(Fixture.address, notify: .none))
        }
        #expect(stub.requests.count == 2)
    }

    @Test func `an insert on a taken id restores the event with a patch`() async throws {
        let stub = StubBackend { request in
            request.method == "POST" ? (409, Fixture.error(409, "duplicate", "The requested identifier already exists.")) : (200, Fixture.text("event-timed"))
        }
        let event = try Fixture.event("event-timed")

        let outcome = try await Fixture.provider(stub).perform(.insert(event, notify: .all))

        #expect(stub.requests.map(\.method) == ["POST", "PATCH"])
        let patch = try #require(stub.requests.last)
        #expect(Fixture.path(patch) == "/calendar/v3/calendars/ada@example.com/events/0g4q8ojp5u1n0b9c2d3e4f5g6h")
        #expect(Fixture.query(patch.url)["sendUpdates"] == "all")
        let body = try Fixture.object(patch.body)
        #expect(body["status"] as? String == "confirmed" && body["id"] == nil)
        guard case .event(let restored, _) = outcome else { Issue.record("expected an event, got \(outcome)"); return }
        #expect(restored.id == event.id)
    }

    @Test func `an occurrence is deleted and restored by its instance id`() async throws {
        let key = OccurrenceKey(series: Fixture.series, originalStart: .instant(Fixture.instant("2026-12-11T08:00:00Z")))
        let instance = Event(
            id: Fixture.series, calendar: Fixture.calendar, role: .exception(of: Fixture.series, originalStart: key.originalStart),
            title: "Standup", time: Fixture.timed("2026-12-11T08:00:00Z", "2026-12-11T08:15:00Z")
        )
        let stub = StubBackend { request in
            request.method == "DELETE" ? (204, "") : (200, String(decoding: GoogleEventWrite.insert(instance).body, as: UTF8.self))
        }
        let provider = Fixture.provider(stub)

        let deleted = try await provider.perform(.delete(instance.address, notify: .none))
        _ = try await provider.perform(.insert(instance, notify: .none))

        guard case .cancelled(let cancelled, let calendar) = deleted else { Issue.record("expected a cancellation, got \(deleted)"); return }
        #expect(cancelled == key && calendar == Fixture.calendar)
        #expect(stub.requests.map(\.method) == ["DELETE", "PATCH"])
        #expect(stub.requests.allSatisfy { $0.url.lastPathComponent == "7qhq3pf6gvf1fiv1lcp2grrpcg_20261211T080000Z" })
    }

    @Test func `only a label write asks for event label version 1`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("event-timed")) }
        let provider = Fixture.provider(stub)
        let event = try Fixture.event("event-timed")
        var labelled = event
        labelled.appearance = .label(LabelID("l1")!)
        var painted = event
        painted.appearance = .palette(ColorKey("3"))

        _ = try await provider.perform(.patch(Fixture.address, EventPatch(from: event, to: labelled), notify: .none))
        _ = try await provider.perform(.patch(Fixture.address, EventPatch(from: event, to: painted), notify: .none))

        #expect(stub.requests.map { Fixture.query($0.url)["eventLabelVersion"] } == ["1", nil])
        #expect(stub.requests.map { String(decoding: $0.body, as: UTF8.self) } == [#"{"eventLabelId":"l1"}"#, #"{"colorId":"3"}"#])
    }

    @Test func `a reply patches the guest list with the new answer`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("event-attendees")) }
        let invite = try Fixture.event("event-attendees")

        _ = try await Fixture.provider(stub).perform(.respond(invite.address, Response(.accepted, note: "On my way")))

        #expect(stub.requests.map(\.method) == ["GET", "PATCH"])
        let attendees = try #require(Fixture.object(stub.requests[1].body)["attendees"] as? [NSDictionary])
        let mine = attendees.first { $0["self"] as? Bool == true }
        #expect(mine?["responseStatus"] as? String == "accepted" && mine?["comment"] as? String == "On my way")
        #expect(attendees.count == invite.attendees.count)
    }

    @Test func `a reply to an event without the user as a guest is rejected`() async throws {
        let stub = StubBackend { _ in (200, Fixture.text("event-timed")) }

        await #expect(throws: ProviderError.rejected("You are not a guest of this event.")) {
            try await Fixture.provider(stub).perform(.respond(Fixture.address, Response(.declined)))
        }
        #expect(stub.requests.map(\.method) == ["GET"])
    }

    @Test func `a move posts to the move endpoint with the destination`() async throws {
        let team = CalendarID(account: Fixture.account, remote: "team#1@group.calendar.google.com")
        let stub = StubBackend { _ in (200, Fixture.text("event-timed")) }

        let outcome = try await Fixture.provider(stub).perform(.move(Fixture.address, to: team, notify: .externalOnly))

        let request = try #require(stub.requests.first)
        #expect(request.method == "POST" && Fixture.path(request) == "/calendar/v3/calendars/ada@example.com/events/0g4q8ojp5u1n0b9c2d3e4f5g6h/move")
        #expect(Fixture.query(request.url) == ["destination": "team#1@group.calendar.google.com", "sendUpdates": "externalOnly"])
        guard case .event(let moved, _) = outcome else { Issue.record("expected an event, got \(outcome)"); return }
        #expect(moved.calendar == team)
    }

    @Test func `calendar changes and sharing are not supported yet`() async throws {
        let stub = StubBackend { _ in (500, "") }
        let provider = Fixture.provider(stub)

        await #expect(throws: ProviderError.unsupported(.calendarManagement)) { try await provider.perform(.calendar(.clear(Fixture.calendar))) }
        await #expect(throws: ProviderError.unsupported(.calendarManagement)) { try await provider.sharing(of: Fixture.calendar) }
        #expect(stub.requests.isEmpty)
    }
}

struct GoogleAccountWiringTests {
    typealias Fixture = GoogleFixture

    static func me(_ kind: String) -> String {
        #"{"userKey":"k","identity":"g:1","accounts":[{"id":"\#(StubBackend.accountID)","kind":"\#(kind)","email":"ada@example.com","status":"active"}]}"#
    }

    static func config(_ request: RecordedRequest) -> String {
        #"{"providers":{"google":{"calendarApi":"http://\#(request.url.host()!)/calendar/v3"},"microsoft":{"graphApi":"x"}}}"#
    }

    static func open(_ stub: StubBackend) async throws -> Moneta {
        let service = AccountService(client: stub.client(), presenter: ScriptedPresenter { $0 })
        return await Moneta.open(store: try Store(file: nil), accountService: service)
    }

    @Test func `a Google account syncs its calendars and events through the configured API`() async throws {
        let stub = StubBackend { request in
            switch Fixture.path(request) {
            case "/v1/me": (200, Self.me("google"))
            case "/v1/config": (200, Self.config(request))
            case "/v1/accounts/\(StubBackend.accountID)/token": (200, #"{"accessToken":"g-token","expiresAt":4102444800000}"#)
            case "/calendar/v3/users/me/calendarList": (200, Fixture.text("calendar-list"))
            case "/calendar/v3/calendars/ada@example.com/events": (200, Fixture.text("events-recurring-page"))
            case "/v1/records": (200, #"{"seq":0,"records":[]}"#)
            default: (200, #"{"items":[],"nextSyncToken":"empty"}"#)
            }
        }
        let moneta = try await Self.open(stub)

        let report = try await moneta.syncNow()

        #expect(report.pulled == 4)
        #expect(await moneta.calendars().first { _ in true }?.count == 3)
        let google = stub.requests.filter { Fixture.path($0).hasPrefix("/calendar/v3/") }
        #expect(google.count == 4 && google.allSatisfy { $0.authorization == "Bearer g-token" })
    }

    @Test func `a Microsoft sign-in says Microsoft calendars are not available yet`() async throws {
        let moneta = try await Self.open(StubBackend { _ in (200, Self.me("microsoft")) })

        await #expect(throws: MonetaError.unsupported(.microsoftCalendars)) { try await moneta.syncNow() }
    }

    @Test func `a revoked Google grant asks the user to sign in again`() async throws {
        let stub = StubBackend { request in
            switch Fixture.path(request) {
            case "/v1/me": (200, Self.me("google"))
            case "/v1/config": (200, Self.config(request))
            default: (409, #"{"reason":"needsReauth"}"#)
            }
        }
        let moneta = try await Self.open(stub)

        await #expect(throws: MonetaError.accountNeedsReauth(StubBackend.accountID)) { try await moneta.syncNow() }
    }
}
