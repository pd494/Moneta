import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct AppEditsTests {
    let google: Google
    let la = TimeZone(identifier: "America/Los_Angeles")!

    init() async throws {
        google = try await Google()
    }

    func local(_ text: String) -> Date { at(text, la.identifier) }

    func calendars(_ events: [Event]) async throws -> LoadedCalendars {
        var loaded = LoadedCalendars()
        loaded.add(.calendars(try await google.moneta.calendars.list()))
        loaded.add(.events(events, calendar: testCalendar))
        return loaded
    }

    func created(_ made: Made, _ title: String, from start: String, to end: String, rule: String? = nil) async throws -> Event {
        var edit = EventEdit()
        edit.id = UUID().uuidString.lowercased().replacing("-", with: "")
        edit.title = title
        edit.start = local(start)
        edit.end = local(end)
        edit.startZone = la
        edit.recurrence = rule.map { [$0] }
        let event = try await google.moneta.events.create(in: testCalendar, edit)
        await made.add(event.id)
        #expect(event.id == edit.id)
        return event
    }

    func occurrence(of series: Event, on day: String) throws -> Event {
        let occurrences = Occurrences([series], zone: la)
        return occurrences.event(try #require(occurrences.occurrences(in: DateInterval(start: local(day), duration: 86_400)).first))
    }

    func instances(_ series: String) async throws -> [Object] {
        try await google.items(google.eventPath(series) + "/instances?maxResults=50")
    }

    func starts(_ series: String) async throws -> [String] {
        try await instances(series).map { value($0, "start", "dateTime") ?? "-" }.sorted()
    }

    func status(_ id: String) async throws -> String? {
        let reply = try await google.call("GET", google.eventPath(id))
        return reply.status == 200 ? value(reply.object, "status") : "gone"
    }

    @Test func createStoresTheClientIDTitleAndTimes() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app create", from: "2031-02-03 09:00", to: "2031-02-03 10:15")
            let stored = try await google.event(event.id)
            #expect(value(stored, "summary") == "Moneta e2e app create")
            #expect(value(stored, "start", "dateTime") == "2031-02-03T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2031-02-03T10:15:00-08:00")
        }
    }

    @Test func aRepeatedCreateReturnsTheStoredEventAndADeletedIDStaysRefused() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app create twice", from: "2031-02-04 09:00", to: "2031-02-04 10:00")
            var again = EventEdit()
            again.id = event.id
            again.title = "Moneta e2e app create twice"
            again.start = local("2031-02-04 09:00")
            again.end = local("2031-02-04 10:00")
            again.startZone = la
            let repeated = try await google.moneta.events.create(in: testCalendar, again)
            #expect(repeated.id == event.id)
            #expect(repeated.summary == "Moneta e2e app create twice")

            try await google.moneta.events.delete(event.id, in: testCalendar)
            await rejects(409) { try await google.moneta.events.create(in: testCalendar, again) }
        }
    }

    @Test func anAllDayCreateCoversItsDay() async throws {
        try await google.scoped { made in
            var edit = EventEdit()
            edit.title = "Moneta e2e app all day"
            edit.allDay = true
            edit.start = local("2031-02-04")
            edit.end = local("2031-02-05")
            edit.startZone = la
            let event = try await google.moneta.events.create(in: testCalendar, edit)
            await made.add(event.id)
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "date") == "2031-02-04")
            #expect(value(stored, "end", "date") == "2031-02-05")
        }
    }

    @Test func editChangesTheTitleLocationAndNotes() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app edit", from: "2031-02-05 09:00", to: "2031-02-05 10:00")
            var edit = EventEdit()
            edit.title = "Moneta e2e app edited"
            edit.location = "Room 7"
            edit.description = "Bring the plan"
            _ = try await google.moneta.events.edit(event.id, in: testCalendar, edit)
            let stored = try await google.event(event.id)
            #expect(value(stored, "summary") == "Moneta e2e app edited")
            #expect(value(stored, "location") == "Room 7")
            #expect(value(stored, "description") == "Bring the plan")
            #expect(value(stored, "start", "dateTime") == "2031-02-05T09:00:00-08:00")
        }
    }

    @Test func aMoveToAnotherDayMatchesTheLocalChange() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app move", from: "2031-02-06 09:00", to: "2031-02-06 10:00")
            var edit = EventEdit()
            edit.start = local("2031-02-07 13:30")
            edit.end = local("2031-02-07 14:30")
            let expected = try await calendars([event]).editing(event, scope: .this, edit, zone: la).added[0]
            let saved = try await google.moneta.events.edit(event.id, in: testCalendar, edit)
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2031-02-07T13:30:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2031-02-07T14:30:00-08:00")
            #expect(saved.start.instant(in: la) == expected.start.instant(in: la))
            #expect(saved.end.instant(in: la) == expected.end.instant(in: la))
        }
    }

    @Test func aResizeChangesOnlyTheEnd() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app resize", from: "2031-02-08 09:00", to: "2031-02-08 10:00")
            var edit = EventEdit()
            edit.start = local("2031-02-08 09:00")
            edit.end = local("2031-02-08 09:45")
            _ = try await google.moneta.events.edit(event.id, in: testCalendar, edit)
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2031-02-08T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2031-02-08T09:45:00-08:00")
        }
    }

    @Test func deleteRemovesTheEvent() async throws {
        try await google.scoped { made in
            let event = try await created(made, "Moneta e2e app delete", from: "2031-02-09 09:00", to: "2031-02-09 10:00")
            try await google.moneta.events.delete(event.id, in: testCalendar)
            #expect(try await status(event.id) == "cancelled")
        }
    }

    @Test func thisEventMovesOneOccurrenceByItsClientBuiltID() async throws {
        try await google.scoped { made in
            let series = try await created(made, "Moneta e2e app this", from: "2031-03-03 09:00", to: "2031-03-03 09:30", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let second = try occurrence(of: series, on: "2031-03-04")
            var edit = EventEdit()
            edit.start = local("2031-03-04 11:00")
            edit.end = local("2031-03-04 11:30")
            let saved = try await google.moneta.events.edit(second.id, in: testCalendar, scope: .this, edit)
            #expect(saved.id == second.id)
            #expect(try await starts(series.id) == ["2031-03-03T09:00:00-08:00", "2031-03-04T11:00:00-08:00", "2031-03-05T09:00:00-08:00"])
        }
    }

    @Test func thisAndFollowingSplitsTheSeries() async throws {
        try await google.scoped { made in
            let series = try await created(made, "Moneta e2e app following", from: "2031-03-10 09:00", to: "2031-03-10 09:30", rule: "RRULE:FREQ=DAILY;COUNT=4")
            let third = try occurrence(of: series, on: "2031-03-12")
            var edit = EventEdit()
            edit.id = UUID().uuidString.lowercased().replacing("-", with: "")
            edit.title = "Moneta e2e app followed"
            edit.start = local("2031-03-12 15:00")
            edit.end = local("2031-03-12 15:30")
            await made.add(edit.id!)
            let tail = try await google.moneta.events.edit(third.id, in: testCalendar, scope: .following, edit)
            #expect(tail.id == edit.id)
            #expect(try await starts(series.id) == ["2031-03-10T09:00:00-07:00", "2031-03-11T09:00:00-07:00"])
            #expect(try await starts(tail.id) == ["2031-03-12T15:00:00-07:00", "2031-03-13T15:00:00-07:00"])
            #expect(value(try await google.event(tail.id), "summary") == "Moneta e2e app followed")
        }
    }

    @Test func allEventsShiftEveryOccurrence() async throws {
        try await google.scoped { made in
            let series = try await created(made, "Moneta e2e app all", from: "2031-03-17 09:00", to: "2031-03-17 09:30", rule: "RRULE:FREQ=DAILY;COUNT=3")
            let second = try occurrence(of: series, on: "2031-03-18")
            var edit = EventEdit()
            edit.start = local("2031-03-18 10:00")
            edit.end = local("2031-03-18 10:45")
            let local = try await calendars([series]).editing(second, scope: .all, edit, zone: la).added[0]
            let saved = try await google.moneta.events.edit(second.id, in: testCalendar, scope: .all, edit)
            #expect(try await starts(series.id) == ["2031-03-17T10:00:00-07:00", "2031-03-18T10:00:00-07:00", "2031-03-19T10:00:00-07:00"])
            #expect(saved.start.instant(in: la) == local.start.instant(in: la))
            #expect(saved.end.instant(in: la) == local.end.instant(in: la))
        }
    }

    @Test func deleteScopesRemoveOneTheRestOrAll() async throws {
        try await google.scoped { made in
            let series = try await created(made, "Moneta e2e app delete scopes", from: "2031-04-07 09:00", to: "2031-04-07 09:30", rule: "RRULE:FREQ=DAILY;COUNT=5")
            try await google.moneta.events.delete(try occurrence(of: series, on: "2031-04-08").id, in: testCalendar, scope: .this)
            #expect(try await starts(series.id).count == 4)
            try await google.moneta.events.delete(try occurrence(of: series, on: "2031-04-10").id, in: testCalendar, scope: .following)
            #expect(try await starts(series.id) == ["2031-04-07T09:00:00-07:00", "2031-04-09T09:00:00-07:00"])
            try await google.moneta.events.delete(try occurrence(of: series, on: "2031-04-09").id, in: testCalendar, scope: .all)
            #expect(try await status(series.id) == "cancelled")
        }
    }
}
