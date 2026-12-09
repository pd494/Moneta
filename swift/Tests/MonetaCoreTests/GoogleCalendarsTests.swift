import Foundation
@testable import MonetaCore
import Testing

private typealias Fixture = GoogleFixture

private let team = CalendarID(account: Fixture.account, remote: "team@group.calendar.google.com")
private let sam = EmailAddress("sam@example.com")!

private func stub(answering write: (status: Int, body: String) = (200, "{}")) -> StubBackend {
    StubBackend { request in request.method == "GET" ? (200, Fixture.text("calendar-list")) : write }
}

private func writes(_ stub: StubBackend) -> [RecordedRequest] {
    stub.requests.filter { $0.method != "GET" }
}

private func body(_ request: RecordedRequest) throws -> NSDictionary {
    try Fixture.object(request.body)
}

struct GoogleCalendarsOpsTests {
    private static let before = CalendarEntry(id: team, name: "Team", timeZone: Fixture.zurich, access: .owner, isPrimary: false)

    private static func patch(_ change: (inout CalendarEntry) -> Void) -> CalendarOp {
        var after = before
        change(&after)
        return .update(team, CalendarPatch(from: before, to: after))
    }

    @Test func `a created calendar is posted with its shared fields and the refreshed list comes back`() async throws {
        let backend = stub()
        let draft = CalendarDraft(name: "Side project", timeZone: Fixture.zurich, notes: "Demo", location: "Zurich")

        let outcome = try await Fixture.provider(backend).perform(.calendar(.create(draft)))

        let post = try #require(writes(backend).first)
        #expect(Fixture.path(post) == "/calendar/v3/calendars" && post.method == "POST")
        #expect(try body(post) == ["summary": "Side project", "timeZone": "Europe/Zurich", "description": "Demo", "location": "Zurich"])
        guard case .calendars(let calendars, let account) = outcome else { Issue.record("expected calendars, got \(outcome)"); return }
        #expect(calendars.count == 3 && account == Fixture.account)
    }

    @Test func `shared fields go to the calendar and personal fields go to the calendar list entry`() async throws {
        let backend = stub()
        let color = try #require(CalendarColor("#0088aa"))
        let op = Self.patch {
            $0.name = "Renamed"
            $0.notes = nil
            $0.color = color
            $0.isHidden = true
        }

        _ = try await Fixture.provider(backend).perform(.calendar(op))

        let requests = writes(backend)
        #expect(requests.map { "\($0.method) \(Fixture.path($0))" } == [
            "PATCH /calendar/v3/calendars/team@group.calendar.google.com",
            "PATCH /calendar/v3/users/me/calendarList/team@group.calendar.google.com",
        ])
        #expect(try body(requests[0]) == ["summary": "Renamed"])
        #expect(try body(requests[1]) == ["backgroundColor": "#0088aa", "hidden": true])
        #expect(Fixture.query(requests[1].url) == ["colorRgbFormat": "true"] && Fixture.query(requests[0].url).isEmpty)
    }

    @Test func `a change to reminders and notices only touches the calendar list entry`() async throws {
        let backend = stub()
        let reminder = try Reminder(.popup, minutesBefore: 15)
        let op = Self.patch {
            $0.defaultReminders = [reminder]
            $0.notifications = [.eventChange, .agenda]
        }

        _ = try await Fixture.provider(backend).perform(.calendar(op))

        let request = try #require(writes(backend).first)
        #expect(writes(backend).count == 1 && Fixture.path(request).contains("/calendarList/"))
        let expected: NSDictionary = [
            "defaultReminders": [["method": "popup", "minutes": 15]],
            "notificationSettings": ["notifications": [["type": "agenda", "method": "email"], ["type": "eventChange", "method": "email"]]],
        ]
        #expect(try body(request) == expected)
    }

    @Test func `deleting a missing calendar still succeeds`() async throws {
        let backend = StubBackend { request in
            request.method == "GET" ? (200, Fixture.text("calendar-list")) : (404, Fixture.error(404, "notFound", "Not Found"))
        }

        let outcome = try await Fixture.provider(backend).perform(.calendar(.delete(team)))

        #expect(writes(backend).map { "\($0.method) \(Fixture.path($0))" } == ["DELETE /calendar/v3/calendars/team@group.calendar.google.com"])
        guard case .calendars = outcome else { Issue.record("expected calendars, got \(outcome)"); return }
    }

    @Test func `clearing posts to the primary calendar`() async throws {
        let backend = stub(answering: (204, ""))

        _ = try await Fixture.provider(backend).perform(.calendar(.clear(Fixture.calendar)))

        #expect(writes(backend).map { "\($0.method) \(Fixture.path($0))" } == ["POST /calendar/v3/calendars/primary/clear"])
    }

    @Test func `subscribing inserts a calendar list entry and a repeat is accepted`() async throws {
        let backend = StubBackend { request in
            request.method == "GET" ? (200, Fixture.text("calendar-list")) : (409, Fixture.error(409, "duplicate", "Already exists"))
        }

        _ = try await Fixture.provider(backend).perform(.calendar(.subscribe(team)))

        let post = try #require(writes(backend).first)
        #expect(Fixture.path(post) == "/calendar/v3/users/me/calendarList")
        #expect(try body(post) == ["id": "team@group.calendar.google.com"])
    }

    @Test func `unsubscribing deletes only the calendar list entry`() async throws {
        let backend = stub(answering: (204, ""))

        _ = try await Fixture.provider(backend).perform(.calendar(.unsubscribe(team)))

        #expect(writes(backend).map { "\($0.method) \(Fixture.path($0))" } == ["DELETE /calendar/v3/users/me/calendarList/team@group.calendar.google.com"])
    }

    @Test func `a forbidden calendar change is rejected with Google's reason`() async throws {
        let backend = stub(answering: (403, Fixture.error(403, "forbidden", "Not an owner")))

        await #expect(throws: ProviderError.rejected("Google rejected the request: Not an owner")) {
            try await Fixture.provider(backend).perform(.calendar(.delete(team)))
        }
    }
}

struct GoogleCalendarsSharingTests {
    private static let aclPath = "/calendar/v3/calendars/team@group.calendar.google.com/acl"

    @Test func `sharing inserts an ACL rule and asks Google to notify the person`() async throws {
        let backend = stub()

        _ = try await Fixture.provider(backend).perform(.calendar(.share(team, AclRule(scope: .user(sam), role: .reader))))

        let post = try #require(writes(backend).first)
        #expect(post.method == "POST" && Fixture.path(post) == Self.aclPath)
        #expect(Fixture.query(post.url) == ["sendNotifications": "true"])
        #expect(try body(post) == ["role": "reader", "scope": ["type": "user", "value": "sam@example.com"]])
    }

    @Test func `sharing again with a new role patches the existing rule`() async throws {
        let backend = StubBackend { request in
            switch request.method {
            case "GET": (200, Fixture.text("calendar-list"))
            case "POST": (409, Fixture.error(409, "duplicate", "Already exists"))
            default: (200, "{}")
            }
        }

        _ = try await Fixture.provider(backend).perform(.calendar(.share(team, AclRule(scope: .user(sam), role: .writer))))

        let requests = writes(backend)
        #expect(requests.map(\.method) == ["POST", "PATCH"])
        #expect(Fixture.path(requests[1]) == "\(Self.aclPath)/user:sam@example.com")
        #expect(Fixture.query(requests[1].url) == ["sendNotifications": "true"])
        #expect(try body(requests[1]) == ["role": "writer"])
    }

    @Test func `public sharing uses the default scope without a value`() async throws {
        let backend = stub()

        _ = try await Fixture.provider(backend).perform(.calendar(.share(team, AclRule(scope: .default, role: .freeBusyReader))))
        _ = try await Fixture.provider(backend).perform(.calendar(.unshare(team, .default)))

        let requests = writes(backend)
        #expect(try body(requests[0]) == ["role": "freeBusyReader", "scope": ["type": "default"]])
        #expect(requests[1].method == "DELETE" && Fixture.path(requests[1]) == "\(Self.aclPath)/default")
    }

    @Test func `unsharing deletes the rule and a rule that is already gone is fine`() async throws {
        let backend = StubBackend { request in
            request.method == "GET" ? (200, Fixture.text("calendar-list")) : (404, Fixture.error(404, "notFound", "Not Found"))
        }

        _ = try await Fixture.provider(backend).perform(.calendar(.unshare(team, .domain("example.com"))))

        #expect(writes(backend).map { "\($0.method) \(Fixture.path($0))" } == ["DELETE \(Self.aclPath)/domain:example.com"])
    }

    @Test func `transferring ownership inserts an owner rule for the new owner`() async throws {
        let backend = stub()

        _ = try await Fixture.provider(backend).perform(.calendar(.transferOwnership(team, to: sam)))

        let post = try #require(writes(backend).first)
        #expect(Fixture.path(post) == Self.aclPath)
        #expect(try body(post) == ["role": "owner", "scope": ["type": "user", "value": "sam@example.com"]])
    }

    @Test func `the ACL list maps every rule Moneta can show and skips revoked ones`() async throws {
        let backend = StubBackend { request in
            Fixture.query(request.url)["pageToken"] == "more"
                ? (200, #"{"items":[{"id":"user:late@example.com","scope":{"type":"user","value":"late@example.com"},"role":"reader"}]}"#)
                : (200, Fixture.text("acl-list").replacingOccurrences(of: "\"nextSyncToken\"", with: "\"nextPageToken\": \"more\", \"nextSyncToken\""))
        }

        let rules = try await Fixture.provider(backend).sharing(of: team)

        let late = try #require(EmailAddress("late@example.com"))
        let ada = try #require(EmailAddress("ada@example.com"))
        let delegate = try #require(EmailAddress("delegate@example.com"))
        let group = try #require(EmailAddress("team@example.com"))
        #expect(rules == [
            AclRule(scope: .user(ada), role: .owner), AclRule(scope: .user(sam), role: .writer),
            AclRule(scope: .user(delegate), role: .writer), AclRule(scope: .group(group), role: .reader),
            AclRule(scope: .domain("example.com"), role: .freeBusyReader), AclRule(scope: .default, role: .reader),
            AclRule(scope: .user(late), role: .reader),
        ])
        #expect(backend.requests.allSatisfy { Fixture.path($0) == Self.aclPath })
    }
}
