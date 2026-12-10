import Foundation
import Testing

@testable import Moneta

actor Seen {
    var ids: Set<String> = []
    var refreshes = 0
    var notices = 0
    var calendars: Set<String> = []
    var failure: (any Error)?

    func fail(_ error: any Error) {
        failure = error
    }

    func record(_ named: JSON?) {
        notices += 1
        if case .array(let ids)? = named { calendars.formUnion(ids.compactMap(\.string)) }
    }

    func record(_ days: [AgendaDay]) {
        refreshes += 1
        for day in days { ids.formUnion(day.events.map(\.id)) }
    }
}

@Suite(.enabled(if: hasSession), .serialized, .timeLimit(.minutes(12)))
struct AgendaEndToEndTests {
    let google: Google
    let la = TimeZone(identifier: "America/Los_Angeles")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    init() async throws {
        google = try await Google()
    }

    func path(_ id: String? = nil) -> String {
        "calendars/\(google.moneta.segment(testCalendar))/events" + (id.map { "/\(google.moneta.segment($0))" } ?? "")
    }

    func scoped(_ body: (Made) async throws -> Void) async throws {
        let made = Made()
        do {
            try await body(made)
        } catch {
            await clean(made)
            throw error
        }
        await clean(made)
    }

    func clean(_ made: Made) async {
        await Task {
            for id in await made.ids { _ = try? await google.call("DELETE", path(id) + "?sendUpdates=none") }
        }.value
    }

    func create(_ made: Made, _ title: String, start: Date, _ edit: EventEdit) async throws -> Event {
        var edit = edit
        edit.title = title
        edit.start = start
        let event = try await google.moneta.createEvent(in: testCalendar, edit)
        await made.add(event.id)
        return event
    }

    func days(_ agenda: [AgendaDay], showing id: String) -> [String] {
        agenda.filter { $0.events.contains { $0.id == id } }.map(\.date)
    }

    @Test func eventsShowOnEveryDayTheyCoverInAnyZone() async throws {
        try await scoped { made in
            let night = try await create(
                made, "Moneta e2e night", start: at("2035-09-05 22:00", "America/Los_Angeles"),
                edit { $0.end = at("2035-09-06 02:00", "America/Los_Angeles"); $0.startZone = la })
            let trip = try await create(
                made, "Moneta e2e trip", start: at("2035-09-10", "America/Los_Angeles"),
                edit { $0.end = at("2035-09-13", "America/Los_Angeles"); $0.allDay = true })

            let storedNight = try await google.get(path(night.id))
            #expect(value(storedNight, "start", "dateTime") == "2035-09-05T22:00:00-07:00")
            #expect(value(storedNight, "end", "dateTime") == "2035-09-06T02:00:00-07:00")
            let storedTrip = try await google.get(path(trip.id))
            #expect(value(storedTrip, "start", "date") == "2035-09-10")
            #expect(value(storedTrip, "end", "date") == "2035-09-13")

            let month = try await google.moneta.agenda(.month, around: at("2035-09-15", "America/Los_Angeles"), in: la, showDeclined: false)
            #expect(days(month, showing: night.id) == ["2035-09-05", "2035-09-06"])
            #expect(days(month, showing: trip.id) == ["2035-09-10", "2035-09-11", "2035-09-12"])

            let inTokyo = try await google.moneta.agenda(.week, around: at("2035-09-06", "Asia/Tokyo"), in: tokyo, showDeclined: false)
            #expect(days(inTokyo, showing: night.id) == ["2035-09-06"])
            let tripInTokyo = try await google.moneta.agenda(.week, around: at("2035-09-10", "Asia/Tokyo"), in: tokyo, showDeclined: false)
            #expect(days(tripInTokyo, showing: trip.id) == ["2035-09-10", "2035-09-11", "2035-09-12"])
        }
    }

    @Test func aWeekStartsOnTheDayInTheGoogleSetting() async throws {
        let setting = try await google.get("users/me/settings/weekStart")
        let text = try #require(value(setting, "value"))
        let weekStart = try #require(Int(text))
        for day in ["2035-09-05", "2035-09-09", "2035-09-08"] {
            let week = try await google.moneta.agenda(.week, around: at(day, "America/Los_Angeles"), in: la, showDeclined: false)
            #expect(week.count == 7)
            #expect(Calendar.gregorian(la).component(.weekday, from: at(week[0].date, "America/Los_Angeles")) == weekStart + 1)
        }
    }

    @Test func aDeclinedEventIsHiddenUnlessAsked() async throws {
        try await scoped { made in
            let body = """
                {"summary":"Moneta e2e declined","start":{"dateTime":"2035-10-05T09:00:00-07:00"},"end":{"dateTime":"2035-10-05T10:00:00-07:00"},
                 "attendees":[{"email":"\(testCalendar)","responseStatus":"declined"},{"email":"guest@example.com"}]}
                """
            let reply = try await google.call("POST", path() + "?sendUpdates=none", body: body)
            let id = try #require(value(reply.object, "id"))
            await made.add(id)
            let hidden = try await google.moneta.agenda(.day, around: at("2035-10-05", "America/Los_Angeles"), in: la, showDeclined: false)
            #expect(days(hidden, showing: id) == [])
            let shown = try await google.moneta.agenda(.day, around: at("2035-10-05", "America/Los_Angeles"), in: la, showDeclined: true)
            #expect(days(shown, showing: id) == ["2035-10-05"])
        }
    }

    @Test func anAnnouncedChangeNamesTheCalendarGoogleChanged() async throws {
        try await scoped { made in
            let me = try #require(try await google.moneta.accounts().first { $0.kind == .google }?.email)
            let seen = Seen()
            let moneta = google.moneta
            let watching = Task {
                do {
                    try await moneta.watch(resyncEvery: .seconds(3600)) { await seen.record($0["calendars"]) }
                } catch {
                    await seen.fail(error)
                }
            }
            defer { watching.cancel() }

            try await waitFor(seen) { await $0.notices > 0 }
            let event = try await create(made, "Moneta e2e announce", start: at("2035-11-05 09:00", "America/Los_Angeles"), edit { $0.guests = [me] })
            let uid = try #require(value(try await google.get(path(event.id)), "iCalUID"))
            try await waitFor(seen) { await $0.calendars.contains(me) }
            let copies = try await google.items("calendars/primary/events?iCalUID=\(uid)")
            #expect(copies.count == 1)
        }
    }

    @Test func watchRefreshesOnATimerForACalendarGoogleDoesNotPushFor() async throws {
        try await scoped { made in
            let seen = Seen()
            let day = at("2035-11-06", "America/Los_Angeles")
            let moneta = google.moneta
            let zone = la
            let watching = Task {
                do {
                    try await moneta.watch(resyncEvery: .seconds(3)) { _ in await seen.record(try await moneta.agenda(.day, around: day, in: zone, showDeclined: false)) }
                } catch {
                    await seen.fail(error)
                }
            }
            defer { watching.cancel() }

            try await waitFor(seen) { await $0.refreshes > 0 }
            let event = try await create(made, "Moneta e2e watch", start: at("2035-11-06 09:00", "America/Los_Angeles"), EventEdit())
            #expect(await !seen.ids.contains(event.id))
            try await waitFor(seen) { await $0.ids.contains(event.id) }
        }
    }

    @Test func aTimedEventOf24HoursOrMoreSitsWithTheAllDayEvents() async throws {
        try await scoped { made in
            let early = try await create(made, "Moneta e2e early", start: at("2035-09-20 01:00", "America/Los_Angeles"), edit { $0.end = at("2035-09-20 02:00", "America/Los_Angeles") })
            let long = try await create(made, "Moneta e2e long", start: at("2035-09-20 12:00", "America/Los_Angeles"), edit { $0.end = at("2035-09-21 12:00", "America/Los_Angeles") })
            let stored = try await google.get(path(long.id))
            #expect(value(stored, "start", "dateTime") == "2035-09-20T12:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2035-09-21T12:00:00-07:00")

            let agenda = try await google.moneta.agenda(.day, around: at("2035-09-20", "America/Los_Angeles"), in: la, showDeclined: false)
            #expect(agenda[0].events.map(\.id) == [long.id, early.id])
        }
    }

    func waitFor(_ seen: Seen, seconds: Int = 600, _ condition: (Seen) async -> Bool) async throws {
        for _ in 0..<seconds {
            if let failure = await seen.failure { throw failure }
            if await condition(seen) { return }
            try await Task.sleep(for: .seconds(1))
        }
        Issue.record("no change notice arrived within \(seconds) seconds")
    }
}
