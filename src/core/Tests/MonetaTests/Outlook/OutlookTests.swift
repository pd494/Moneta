import Foundation
import Synchronization
import Testing

@testable import Moneta

private final class FakeGraph: Sendable {
    let calls = Mutex<[(call: String, query: [String: String], body: JSON?, prefer: String)]>([])
    let replies: @Sendable (String, JSON?) throws -> String?

    init(_ replies: @escaping @Sendable (String, JSON?) throws -> String?) { self.replies = replies }

    var service: Outlook {
        let graph = Graph(email: { "me@example.com" }) { method, url, query, body, prefer in
            let call = method + " " + url.absoluteString.replacingOccurrences(of: Graph.base.absoluteString, with: "")
            self.calls.withLock { $0.append((call, query, body, prefer)) }
            guard let reply = try self.replies(call, body) else { throw HTTPError(404, "no reply to \(call)") }
            return try decode(JSON.self, reply)
        }
        return Outlook(backend: Backend(url: URL(string: "https://fake.example.com")!, sessionFile: "/tmp/no-session"), graph: graph)
    }

    var events: Events { Events(service: service, calendars: Calendars(service: service)) }

    var writes: [String] { calls.withLock { $0.map(\.call).filter { !$0.hasPrefix("GET") } } }

    func body(of call: String) -> JSON? { calls.withLock { $0.last { $0.call == call }?.body } }
}

private func occurrence(_ id: String, _ type: String, _ start: String, _ extra: String = "") -> String {
    #"{"id":"\#(id)","type":"\#(type)","subject":"Daily","start":{"dateTime":"\#(start)","timeZone":"UTC"},"end":{"dateTime":"\#(start.replacingOccurrences(of: ":00:00", with: ":30:00"))","timeZone":"UTC"},"originalStartTimeZone":"Eastern Standard Time","isOrganizer":true\#(extra)}"#
}

private let daily = occurrence("series", "seriesMaster", "2027-03-10T14:00:00.0000000", #","iCalUId":"uid","recurrence":{"pattern":{"type":"daily","interval":1},"range":{"type":"noEnd","startDate":"2027-03-10","recurrenceTimeZone":"Eastern Standard Time"}}"#)
private let moved = occurrence("moved", "exception", "2027-03-16T20:00:00.0000000", #","seriesMasterId":"series","originalStart":"2027-03-16T13:00:00Z""#).replacingOccurrences(of: "Daily", with: "Moved")
private let details = #"{"responses":[{"id":"0","status":200,"body":{"id":"series","cancelledOccurrences":["OID.series.2027-03-15"],"exceptionOccurrences":[\#(moved)]}}]}"#
private let window = [
    occurrence("i14", "occurrence", "2027-03-14T13:00:00.0000000", #","originalStart":"2027-03-14T13:00:00Z""#),
    occurrence("i15", "occurrence", "2027-03-15T13:00:00.0000000", #","originalStart":"2027-03-15T13:00:00Z""#),
    occurrence("i16", "occurrence", "2027-03-16T13:00:00.0000000", #","originalStart":"2027-03-16T13:00:00Z""#),
].joined(separator: ",")
private let single = occurrence("one", "singleInstance", "2027-03-15T13:00:00.0000000")
private let meeting = occurrence("one", "singleInstance", "2027-03-15T13:00:00.0000000", #","attendees":[{"type":"required","emailAddress":{"address":"sam@example.com"}}]"#)

@Test func aFullListHoldsSeriesExceptionsAndCancelledOccurrencesFromEveryPage() async throws {
    let graph = FakeGraph { call, _ in
        switch call {
        case "GET me/calendars/work%3D/events": #"{"value":[\#(single)],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/next?$skip=1"}"#
        case "GET me/next?$skip=1", "GET me/next?%24skip=1": #"{"value":[\#(daily)]}"#
        case "POST $batch": details
        default: nil
        }
    }
    let listed = try await graph.service.listing("calendars/work%3D/events", query: ["maxResults": "2500"], as: [String: JSON].self)
    #expect(listed.syncToken == nil)
    let events = try listed.items.map(Event.init)
    #expect(events.map(\.id) == ["one", "series", "moved", "OID.series.2027-03-15"])
    #expect(events.dropFirst().allSatisfy { $0.iCalUID == "uid" })
    #expect(events[2].originalStartTime?.instant(in: .gmt) == at("2027-03-16 09:00", newYork))
    #expect(events[3].originalStartTime?.instant(in: .gmt) == at("2027-03-15 09:00", newYork))
    let shown = calls(graph).first!
    #expect(shown.query["$expand"] == KeptFields.expand)
    #expect(shown.prefer.contains(#"IdType="ImmutableId""#))
    let batched = graph.body(of: "POST $batch")?["requests"]?[0]?["url"]?.string ?? ""
    #expect(batched.hasPrefix("/me/calendars/work%3D/events/series?"))
}

private func calls(_ graph: FakeGraph) -> [(call: String, query: [String: String], body: JSON?, prefer: String)] { graph.calls.withLock { $0 } }

@Test func aPageLinkToAnotherHostIsNeverFollowed() async {
    let graph = FakeGraph { _, _ in #"{"value":[],"@odata.nextLink":"https://example.com/steal"}"# }
    await #expect(throws: HTTPError.self) { try await graph.service.list("users/me/calendarList", as: CalendarListEntry.self) }
    #expect(calls(graph).count == 1)
}

@Test func aBatchTriesALimitedRequestAgainAndSkipsAMissingOne() async throws {
    let tries = Mutex(0)
    let graph = FakeGraph { _, _ in
        tries.withLock { count in
            count += 1
            return count
        } == 1
            ? #"{"responses":[{"id":"1","status":404},{"id":"0","status":429,"headers":{"Retry-After":"1"}}]}"#
            : #"{"responses":[{"id":"0","status":200,"body":{"id":"a"}}]}"#
    }
    let replies = try await graph.service.graph.each(["me/events/a", "me/events/b"], query: [:])
    #expect(replies == [["id": .string("a")], nil])
}

@Test func calendarsReadAsGoogleEntries() async throws {
    let graph = FakeGraph { call, _ in
        call == "GET me/calendars" ? ##"""
            {"value":[{"id":"a","name":"Calendar","color":"auto","hexColor":"","isDefaultCalendar":true,"canEdit":true,"canShare":true},
            {"id":"b","name":"Team","color":"lightRed","hexColor":"#aa0000","canEdit":true,"canShare":false},
            {"id":"c","name":"Holidays","color":"lightTeal","hexColor":"","canEdit":false}]}
            """## : nil
    }
    let entries = try await Calendars(service: graph.service).list()
    #expect(entries.map(\.accessRole) == [.owner, .writer, .reader])
    #expect(entries.map(\.primary) == [true, nil, nil])
    #expect(entries.map(\.backgroundColor) == [nil, "#aa0000", "#4ecdc4"])
    #expect(entries.allSatisfy { $0.selected == true })
}

@Test func aCalendarIsRenamedAndWhatOutlookCannotStoreIsRefused() async throws {
    let graph = FakeGraph { _, _ in #"{"id":"a","name":"New","canEdit":true,"canShare":true}"# }
    let calendars = Calendars(service: graph.service)
    #expect(try await calendars.edit("a", name: "New", colorID: "9").name == "New")
    #expect(graph.body(of: "PATCH me/calendars/a") == ["color": .string("lightRed")])
    await #expect(throws: HTTPError.self) { try await calendars.edit("a", hidden: true) }
}

@Test func creatingARepeatingEventRemovesItsExcludedDates() async throws {
    let graph = FakeGraph { call, _ in
        switch call {
        case "POST me/calendars/work/events": daily
        case "GET me/calendars/work/events/series/instances": #"{"value":[\#(window)]}"#
        case "DELETE me/calendars/work/events/i15": "null"
        default: nil
        }
    }
    let start = Event.Time.wire(at("2027-03-10 09:00", newYork), in: newYork)
    let created = try await graph.events.call("POST", "work", body: [
        "id": .string("client1"), "summary": .string("Daily"), "start": start, "end": start,
        "recurrence": .array([.string("RRULE:FREQ=DAILY"), .string("EXDATE:20270315T130000Z")]), "extendedProperties": ["shared": ["monetaTodo": .string("t1")]],
    ], write: true)
    #expect(created.id == "series")
    #expect(created.todo == "t1")
    #expect(graph.writes == ["POST me/calendars/work/events", "DELETE me/calendars/work/events/i15"])
    #expect(graph.body(of: "POST me/calendars/work/events")?["transactionId"] == .string("client1"))
}

@Test func endingASeriesKeepsItsCancelledAndChangedOccurrences() async throws {
    let graph = FakeGraph { call, _ in
        switch call {
        case "GET me/calendars/work/events/series", "PATCH me/calendars/work/events/series": daily
        case "POST $batch": details
        case "GET me/calendars/work/events/series/instances": #"{"value":[\#(window)]}"#
        case "DELETE me/calendars/work/events/i15", "PATCH me/calendars/work/events/i16": "null"
        default: nil
        }
    }
    _ = try await graph.events.update("series", in: "work", fields: ["recurrence": .array([.string("RRULE:FREQ=DAILY;COUNT=20")])], notify: .none)
    #expect(graph.writes == ["POST $batch", "PATCH me/calendars/work/events/series", "DELETE me/calendars/work/events/i15", "PATCH me/calendars/work/events/i16"])
    let redone = graph.body(of: "PATCH me/calendars/work/events/i16")
    #expect(redone?["subject"] == .string("Moved"))
    #expect(redone?["start"] == ["dateTime": .string("2027-03-16T16:00:00"), "timeZone": .string("Eastern Standard Time")])
}

@Test func theExceptionsOfASeriesAreFoundByItsUID() async throws {
    let graph = FakeGraph { call, _ in
        call == "GET me/calendars/work/events" ? #"{"value":[\#(daily)]}"# : call == "POST $batch" ? details : nil
    }
    let series = try Event(OutlookEvent(raw: decode(JSON.self, daily), email: "").google.fields)
    let stored = try await graph.events.repeating.exceptions(of: series, in: "work")
    #expect(stored.map(\.event.id) == ["moved", "OID.series.2027-03-15"])
    #expect(calls(graph)[0].query["$filter"] == "iCalUId eq 'uid'")
}

@Test func changingAMeetingWithoutNoticeSendsNothing() async throws {
    let graph = FakeGraph { call, _ in
        ["GET me/calendars/work/events/one", "PATCH me/calendars/work/events/one"].contains(call) ? meeting : call.hasPrefix("DELETE") ? "null" : nil
    }
    var edit = EventEdit()
    edit.title = "New"
    await #expect(throws: HTTPError.self) { try await graph.events.edit("one", in: "work", edit) }
    await #expect(throws: HTTPError.self) { try await graph.events.delete("one", in: "work") }
    #expect(graph.writes.isEmpty)
    edit.notify = .all
    _ = try await graph.events.edit("one", in: "work", edit)
    try await graph.events.delete("one", in: "work", notify: .all)
    #expect(graph.writes == ["PATCH me/calendars/work/events/one", "DELETE me/calendars/work/events/one"])
}

@Test func aSeriesWithAGuestOnOneChangedOccurrenceIsNotChangedMovedOrDeletedWithoutNotice() async throws {
    let invited = details.replacingOccurrences(of: #""seriesMasterId""#, with: #""attendees":[{"emailAddress":{"address":"sam@example.com"}}],"seriesMasterId""#)
    let graph = FakeGraph { call, _ in call == "GET me/calendars/work/events/series" ? daily : call == "POST $batch" ? invited : "null" }
    let weekly: [String: JSON] = ["recurrence": .array([.string("RRULE:FREQ=WEEKLY")])]
    await #expect { try await graph.events.update("series", in: "work", fields: weekly, notify: .none) } throws: { Events.wouldMailGuests($0) }
    await #expect { try await graph.events.delete("series", in: "work") } throws: { Events.wouldMailGuests($0) }
    await #expect(throws: HTTPError.self) { try await graph.service.request("POST", "calendars/work/events/series/move", query: ["destination": "home"]) }
    #expect(graph.writes == ["POST $batch", "POST $batch", "POST $batch"])
}

@Test func excludingADateOfAMeetingWithoutNoticeSendsNothing() async throws {
    let series = daily.replacingOccurrences(of: #""iCalUId""#, with: #""attendees":[{"emailAddress":{"address":"sam@example.com"}}],"iCalUId""#)
    let graph = FakeGraph { call, _ in call == "GET me/calendars/work/events/series" ? series : "null" }
    let rules: [String: JSON] = ["recurrence": .array([.string("RRULE:FREQ=DAILY"), .string("EXDATE:20270315T130000Z")])]
    await #expect { try await graph.events.update("series", in: "work", fields: rules, notify: .none) } throws: { Events.wouldMailGuests($0) }
    #expect(graph.writes.isEmpty)
}

@Test(arguments: [(Event.Response.accepted, "accept"), (.declined, "decline"), (.tentative, "tentativelyAccept")])
func answeringUsesTheOutlookActionAndKeepsItsOwnNotice(response: Event.Response, action: String) async throws {
    let invitation = meeting.replacingOccurrences(of: #""isOrganizer":true"#, with: #""isOrganizer":false"#).replacingOccurrences(of: "sam@", with: "me@")
    let graph = FakeGraph { call, _ in call == "GET me/calendar/events/one" ? invitation : call.hasPrefix("POST") ? "null" : nil }
    let answered = try await graph.events.respond(to: "one", in: "primary", response, comment: "Soon")
    #expect(answered.myAnswer == response)
    #expect(graph.writes == ["POST me/calendar/events/one/\(action)"])
    #expect(graph.body(of: "POST me/calendar/events/one/\(action)") == ["sendResponse": .bool(false), "comment": .string("Soon")])
}

@Test func movingCopiesTheEventAndThenDeletesIt() async throws {
    let graph = FakeGraph { call, _ in
        switch call {
        case "GET me/calendars/work/events/one": single
        case "POST me/calendars/home/events": single.replacingOccurrences(of: #""id":"one""#, with: #""id":"two""#)
        case "DELETE me/calendars/work/events/one": "null"
        default: nil
        }
    }
    var edit = EventEdit()
    edit.calendar = "home"
    let moved = try await graph.events.edit("one", in: "work", edit)
    #expect(moved.id == "two")
    #expect(moved.calendar == "home")
    #expect(graph.writes == ["POST me/calendars/home/events", "DELETE me/calendars/work/events/one"])
}

@Test func sharedSearchesUseTheKeptFieldAndCalendarViewNeedsAWindow() async throws {
    let graph = FakeGraph { _, _ in #"{"value":[\#(single)]}"# }
    #expect(try await graph.events.list(in: ["work"], shared: "monetaTodo=t1").isEmpty)
    #expect(calls(graph)[0].query["$filter"]?.contains(#""monetaTodo":"t1""#) == true)
    #expect(try await graph.events.list(in: ["work"], from: at("2027-03-01", newYork), matching: "DAILY").map(\.id) == ["one"])
    #expect(calls(graph)[1].call == "GET me/calendars/work/calendarView")
    #expect(calls(graph)[1].query["endDateTime"] == "2032-02-28T05:00:00Z")
}

@Test func busyTimesComeFromCalendarsAndFromPeople() async throws {
    let graph = FakeGraph { call, _ in
        switch call {
        case "GET me/calendars/work/calendarView": #"{"value":[\#(single),\#(occurrence("free", "singleInstance", "2027-03-15T15:00:00", #","showAs":"free""#))]}"#
        case "POST me/calendar/getSchedule":
            #"{"value":[{"scheduleItems":[{"status":"tentative","start":{"dateTime":"2027-03-15T17:00:00.0000000","timeZone":"UTC"},"end":{"dateTime":"2027-03-15T18:00:00.0000000","timeZone":"UTC"}}]}]}"#
        default: nil
        }
    }
    let reply = try await FindTime(service: graph.service).freeBusy(of: ["work", "sam@example.com", "gone"], from: at("2027-03-15", newYork), to: at("2027-03-16", newYork))
    #expect(reply.calendars["work"]?.busy.map(\.start) == [at("2027-03-15 09:00", newYork)])
    #expect(reply.calendars["sam@example.com"]?.busy.map(\.start) == [at("2027-03-15 13:00", newYork)])
    #expect(reply.calendars["gone"]?.errors?.first?.reason == "notFound")
}

@Test func aCalendarIsSharedAndUnshared() async throws {
    let permission = #"{"id":"p1","role":"read","emailAddress":{"address":"sam@example.com"}}"#
    let graph = FakeGraph { call, _ in
        switch call {
        case "GET me/calendars/work/calendarPermissions": #"{"value":[{"id":"org","role":"freeBusyRead","emailAddress":{"name":"My Organization"}},\#(permission)]}"#
        case "POST me/calendars/work/calendarPermissions": permission
        case "DELETE me/calendars/work/calendarPermissions/p1": "null"
        default: nil
        }
    }
    let calendars = Calendars(service: graph.service)
    let sam = AclRule.Scope(type: .user, value: "sam@example.com")
    #expect(try await calendars.sharing("work").map(\.role) == [.freeBusyReader, .reader])
    #expect(try await calendars.share("work", with: sam, as: .reader).id == "user:sam@example.com")
    try await calendars.unshare("work", from: sam)
    await #expect(throws: HTTPError.self) { try await calendars.share("work", with: sam, as: .owner) }
}

@Test(arguments: ["calendars/work/events/import", "calendars/work/events/quickAdd", "calendars/primary/clear", "users/me/calendarList"])
func routesOutlookLacksSayTheyAreNotSupported(path: String) async {
    let graph = FakeGraph { _, _ in "{}" }
    await #expect { try await graph.service.request("POST", path) } throws: { ($0 as? HTTPError)?.reason == "unsupported" }
    #expect(calls(graph).isEmpty)
}

@Test func theServiceFollowsTheKindOfTheAccountAndGraphErrorsKeepTheirCode() async throws {
    let backend = Backend(url: URL(string: "https://fake.example.com")!, sessionFile: "/tmp/no-session")
    func service(_ kind: AccountKind) -> any CalendarService { Account(id: "a", kind: kind, email: "me@example.com", status: .active).calendars(from: backend) }
    #expect(service(.microsoft) is Outlook)
    #expect((service(.google) as? Google)?.account == "a")
    let error = failure(404, Data(#"{"error":{"code":"ErrorItemNotFound","message":"Gone"}}"#.utf8), provider: "Outlook")
    #expect(error.errorDescription == "Outlook: 404 ErrorItemNotFound: Gone")
}
