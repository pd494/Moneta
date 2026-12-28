import Foundation
import Testing

@testable import Moneta

func value(_ object: Object, _ keys: String...) -> String? {
    var current: Any? = object
    for key in keys { current = (current as? Object)?[key] }
    return current as? String
}

func at(_ text: String, _ zone: String) -> Date {
    let parts = text.split(whereSeparator: { "- :T".contains($0) }).compactMap { Int($0) }
    let components = DateComponents(
        year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 4 ? parts[4] : 0)
    return Calendar.gregorian(TimeZone(identifier: zone)!).date(from: components)!
}

func edit(_ configure: (inout EventEdit) -> Void) -> EventEdit {
    var edit = EventEdit()
    configure(&edit)
    return edit
}

@Suite(.enabled(if: hasSession), .serialized)
struct EventsTests {
    let google: Google
    let ny = "America/New_York"
    let la = "America/Los_Angeles"

    init() async throws {
        google = try await Google()
    }

    func changes(_ id: String, since before: NSDictionary) async throws -> [String] {
        let after = try await google.stable(id)
        var keys: [String] = []
        for key in Set(before.allKeys.map { "\($0)" } + after.allKeys.map { "\($0)" }) {
            if !(before[key] as AnyObject).isEqual(after[key]) { keys.append("\(key): \(String(describing: before[key])) -> \(String(describing: after[key]))") }
        }
        return keys.sorted()
    }

    func change(_ id: String, _ edit: EventEdit) async throws -> Event {
        try await google.moneta.events.edit(id, in: testCalendar, edit)
    }

    @Test func everyCalendarLoadsTheTestCalendar() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e every calendar", start: at("2027-03-03 09:00", la))
            var found = LoadedCalendars()
            for try await arrival in google.moneta.events.everyCalendar(cachedIn: EventCache(LocalDatabase())) { found.add(arrival) }
            #expect(found.calendars.contains { $0.id == testCalendar })
            let loaded = try #require(found.events.first { $0.id == event.id })
            #expect(loaded.calendar == testCalendar)
            #expect(loaded.color != nil)
        }
    }

    @Test func aTimedEventIsStoredWithItsZoneAndDefaultLength() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e timed", start: at("2027-02-02 09:00", la), edit { $0.location = "Room 4" })
            let stored = try await google.event(event.id)
            #expect(value(stored, "summary") == "Moneta e2e timed")
            #expect(value(stored, "location") == "Room 4")
            #expect(value(stored, "start", "timeZone") == la)
            #expect(value(stored, "start", "dateTime") == "2027-02-02T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2027-02-02T10:00:00-08:00")
        }
    }

    @Test func eventsAcrossTheMarchAndNovemberDSTChanges() async throws {
        try await google.scoped { made in
            let spring = try await google.create(
                made, "Moneta e2e spring", start: at("2027-03-13 23:00", ny),
                edit { $0.end = at("2027-03-14 04:00", ny); $0.startZone = TimeZone(identifier: ny); $0.endZone = TimeZone(identifier: ny) })
            let storedSpring = try await google.event(spring.id, zone: ny)
            #expect(value(storedSpring, "start", "dateTime") == "2027-03-13T23:00:00-05:00")
            #expect(value(storedSpring, "end", "dateTime") == "2027-03-14T04:00:00-04:00")
            #expect(value(storedSpring, "start", "timeZone") == ny)

            let fall = try await google.create(
                made, "Moneta e2e fall", start: at("2027-11-07 00:30", ny),
                edit { $0.end = at("2027-11-07 03:30", ny); $0.startZone = TimeZone(identifier: ny) })
            let storedFall = try await google.event(fall.id, zone: ny)
            #expect(value(storedFall, "start", "dateTime") == "2027-11-07T00:30:00-04:00")
            #expect(value(storedFall, "end", "dateTime") == "2027-11-07T03:30:00-05:00")

            let before = try await google.stable(spring.id)
            _ = try await change(spring.id, edit { $0.start = at("2027-03-20 23:00", self.ny) })
            let moved = try await google.event(spring.id, zone: ny)
            #expect(value(moved, "start", "dateTime") == "2027-03-20T23:00:00-04:00")
            #expect(value(moved, "end", "dateTime") == "2027-03-21T03:00:00-04:00")
            #expect(value(moved, "end", "timeZone") == ny)
            _ = try await change(spring.id, edit { $0.start = at("2027-03-13 23:00", self.ny) })
            #expect(try await changes(spring.id, since: before) == [])
        }
    }

    @Test func aFlightKeepsDifferentStartAndEndZones() async throws {
        try await google.scoped { made in
            let flight = try await google.create(
                made, "Moneta e2e flight", start: at("2027-06-10 22:00", la),
                edit {
                    $0.end = at("2027-06-11 16:00", "Europe/London")
                    $0.startZone = TimeZone(identifier: self.la)
                    $0.endZone = TimeZone(identifier: "Europe/London")
                })
            let stored = try await google.event(flight.id)
            #expect(value(stored, "start", "timeZone") == la)
            #expect(value(stored, "end", "timeZone") == "Europe/London")
            #expect(flight.end.zone?.identifier == "Europe/London")
            _ = try await change(flight.id, edit { $0.end = at("2027-06-11 17:00", "Europe/London") })
            #expect(value(try await google.event(flight.id), "end", "timeZone") == "Europe/London")
        }
    }

    @Test func aMultiDayAllDayEventStoresAnExclusiveEnd() async throws {
        try await google.scoped { made in
            let trip = try await google.create(
                made, "Moneta e2e trip", start: at("2027-07-10", la), edit { $0.allDay = true; $0.end = at("2027-07-13", self.la) })
            #expect(value(try await google.event(trip.id), "end", "date") == "2027-07-13")
            let before = try await google.stable(trip.id)
            _ = try await change(trip.id, edit { $0.start = at("2027-07-20", self.la) })
            let moved = try await google.event(trip.id)
            #expect(value(moved, "start", "date") == "2027-07-20")
            #expect(value(moved, "end", "date") == "2027-07-23")
            _ = try await change(trip.id, edit { $0.start = at("2027-07-10", self.la) })
            #expect(try await changes(trip.id, since: before) == [])
        }
    }

    @Test func draggingTimedToAllDayAndBackLeavesGoogleUnchanged() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e drag", start: at("2027-08-02 14:00", la))
            let before = try await google.stable(event.id)
            _ = try await change(event.id, edit { $0.allDay = true })
            let allDay = try await google.event(event.id)
            #expect(value(allDay, "start", "date") == "2027-08-02")
            #expect(value(allDay, "end", "date") == "2027-08-03")
            _ = try await change(event.id, edit { $0.allDay = false; $0.start = at("2027-08-02 14:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func draggingAnEdgeChangesOnlyTheStartOrOnlyTheEnd() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e edge", start: at("2027-08-03 09:00", la))
            let before = try await google.stable(event.id)
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 08:15", self.la); $0.keepEnd = true })
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-03T08:15:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-03T10:00:00-07:00")
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 09:00", self.la); $0.keepEnd = true })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func anEmptyLocationClearsItWithNull() async throws {
        try await google.scoped { made in
            let event = try await google.create(
                made, "Moneta e2e clear", start: at("2027-10-02 09:00", la), edit { $0.location = "Room 4"; $0.description = "notes" })
            #expect(value(try await google.event(event.id), "location") == "Room 4")
            _ = try await change(event.id, edit { $0.location = ""; $0.description = "" })
            let stored = try await google.event(event.id)
            #expect(stored["location"] == nil)
            #expect(stored["description"] == nil)
            #expect(value(stored, "summary") == "Moneta e2e clear")
        }
    }

    @Test func quickAddReadsASentenceThenAppliesTheOptions() async throws {
        try await google.scoped { made in
            let trip = try await google.moneta.events.quickAdd("Moneta e2e Trip Friday to Sunday", in: testCalendar, edit { $0.location = "Lisbon" })
            await made.add(trip.id)
            let stored = try await google.event(trip.id)
            #expect(value(stored, "summary") == "Moneta e2e Trip" && value(stored, "location") == "Lisbon")
            #expect(value(stored, "start", "date") != nil)
        }
    }

    @Test func listingAWindowAndSearchingFindTheEvents() async throws {
        try await google.scoped { made in
            let day = try await google.create(made, "Moneta e2e window day", start: at("2027-10-07", la), edit { $0.allDay = true })
            let timed = try await google.create(made, "Moneta e2e window timed", start: at("2027-10-07 15:00", la))
            let window = (from: at("2027-10-07", la), to: at("2027-10-08", la))
            let ours = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to)
            #expect(ours.map(\.id) == [day.id, timed.id])
            let selected = try await google.moneta.events.list(in: [], from: window.from, to: window.to)
            #expect(selected.contains { $0.id == timed.id && $0.calendar == testCalendar })
            #expect(try await google.moneta.events.list(in: [testCalendar], matching: "window timed").map(\.id) == [timed.id])
        }
    }

    @Test func importKeepsTheZoneAndRunningItTwiceUpdatesInsteadOfDuplicating() async throws {
        try await google.scoped { made in
            let uid = "moneta-e2e-\(UUID().uuidString)@example.com"
            func calendar(_ title: String) -> String {
                """
                BEGIN:VCALENDAR\r
                VERSION:2.0\r
                BEGIN:VEVENT\r
                UID:\(uid)\r
                DTSTART;TZID=America/New_York:20271101T090000\r
                DTEND;TZID=America/New_York:20271101T100000\r
                SUMMARY:\(title)\r
                END:VEVENT\r
                END:VCALENDAR\r

                """
            }
            let first = try await google.moneta.events.importICS(calendar("Moneta e2e imported"), into: testCalendar)
            for event in first { await made.add(event.id) }
            let stored = try await google.event(first[0].id)
            #expect(value(try await google.event(first[0].id, zone: ny), "start", "dateTime") == "2027-11-01T09:00:00-04:00")
            #expect(value(stored, "iCalUID") == uid)

            let second = try await google.moneta.events.importICS(calendar("Moneta e2e imported again"), into: testCalendar)
            #expect(second.map(\.id) == first.map(\.id))
            let listing = try await google.get(google.eventPath() + "?iCalUID=\(segment(uid))")
            #expect((listing["items"] as? [Object])?.count == 1)
            #expect(value(try await google.event(first[0].id), "summary") == "Moneta e2e imported again")
        }
    }

    @Test func anEventMovesToAnotherCalendar() async throws {
        var other: String?
        for entry in try await google.moneta.calendars.list() where entry.summary == "Moneta e2e" && entry.accessRole == .owner {
            other = entry.id
        }
        guard let other else {
            try Test.cancel("no \"Moneta e2e\" calendar exists to move events to")
        }
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e moving", start: at("2027-10-08 09:00", la))
            let moved = try await change(event.id, edit { $0.calendar = other })
            #expect(moved.calendar == other)
            #expect(try await google.call("GET", google.eventPath(event.id, in: other)).status == 200)
            #expect(value(try await google.event(event.id), "status") == "cancelled")
            _ = try await google.call("DELETE", google.eventPath(event.id, in: other) + "?sendUpdates=none")
        }
    }

    @Test func anEventMovesToPrimaryAndBackThenChangesAndIsDeleted() async throws {
        let primary = try #require(try await google.moneta.calendars.list().first { $0.primary == true }?.id)
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e round trip", start: at("2068-10-08 09:00", la))
            do {
                _ = try await change(event.id, edit { $0.calendar = primary })
                let back = try await google.moneta.events.edit(event.id, in: primary, edit { $0.calendar = testCalendar; $0.title = "Moneta e2e back" })
                #expect(back.calendar == testCalendar)
                _ = try await change(event.id, edit { $0.location = "Room 9" })
                #expect(value(try await google.event(event.id), "summary") == "Moneta e2e back")
                #expect(value(try await google.event(event.id), "location") == "Room 9")
                try await google.moneta.events.delete(event.id, in: testCalendar)
                #expect(value(try await google.event(event.id), "status") == "cancelled")
            } catch {
                let status = try await google.call("DELETE", google.eventPath(event.id, in: primary) + "?sendUpdates=none").status
                #expect(status == 204 || status == 410)
                throw error
            }
        }
    }

    func starts(of uid: String) async throws -> [String] {
        var starts: [String] = []
        for item in try await google.items(google.eventPath() + "?singleEvents=true&orderBy=startTime&iCalUID=\(segment(uid))") {
            starts.append(value(item, "start", "dateTime") ?? value(item, "start", "date") ?? "")
        }
        return starts
    }

    @Test func exportOfASeriesKeepsItsDeletedAndMovedInstances() async throws {
        try await google.scoped { made in
            let uid = "moneta-e2e-\(UUID().uuidString)@example.com"
            let daily = """
                BEGIN:VEVENT
                UID:\(uid)
                DTSTART;TZID=America/Los_Angeles:20320301T090000
                DTEND;TZID=America/Los_Angeles:20320301T100000
                SUMMARY:Moneta e2e daily
                RRULE:FREQ=DAILY;COUNT=4
                END:VEVENT

                """
            let series = try await google.moneta.events.importICS(daily, into: testCalendar)[0]
            await made.add(series.id)
            let instances = try await google.moneta.events.list(in: [testCalendar], from: at("2032-03-01", la), to: at("2032-03-06", la))
                .filter { $0.recurringEventId == series.id }
            _ = try await change(instances[1].id, edit { $0.start = at("2032-03-02 11:00", self.la) })
            try await google.moneta.events.delete(instances[2].id, in: testCalendar)
            let before = try await starts(of: uid)
            #expect(before == ["2032-03-01T09:00:00-08:00", "2032-03-02T11:00:00-08:00", "2032-03-04T09:00:00-08:00"])

            let mine = try await google.moneta.events.list(in: [testCalendar], deleted: true).filter { $0.iCalUID == uid }
            let text = try ICS.format(mine)
            #expect(text.contains("EXDATE;TZID=America/Los_Angeles:20320303T090000\r\n"))
            #expect(text.contains("RECURRENCE-ID;TZID=America/Los_Angeles:20320302T090000\r\n"))

            let copyUID = "moneta-e2e-\(UUID().uuidString)@example.com"
            let copy = try await google.moneta.events.importICS(text.replacingOccurrences(of: uid, with: copyUID), into: testCalendar)
            await made.add(copy[0].id)
            #expect(try await starts(of: copyUID) == before)
        }
    }

    @Test func aStartInTheRepeatedHourOfTheFallBackDayLastsRealMinutes() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e repeated hour", start: at("2032-11-07 01:30", la))
            let stored = try await google.event(event.id, zone: "UTC")
            #expect(value(stored, "start", "dateTime") == "2032-11-07T08:30:00Z")
            #expect(value(stored, "end", "dateTime") == "2032-11-07T09:30:00Z")
            let local = try await google.event(event.id)
            #expect(value(local, "start", "timeZone") == la)
            #expect(value(local, "start", "dateTime") == "2032-11-07T01:30:00-07:00")
        }
    }

    @Test func quickAddWithAZoneReadsTheTypedTimeInThatZone() async throws {
        try await google.scoped { made in
            let paris = TimeZone(identifier: "Europe/Paris")
            let dinner = try await google.moneta.events.quickAdd(
                "Moneta e2e Dinner at 7pm on March 20 2032", in: testCalendar, edit { $0.startZone = paris; $0.endZone = paris })
            await made.add(dinner.id)
            let stored = try await google.event(dinner.id, zone: "Europe/Paris")
            #expect(value(stored, "start", "dateTime") == "2032-03-20T19:00:00+01:00")
            #expect(value(stored, "end", "dateTime") == "2032-03-20T20:00:00+01:00")
        }
    }

    func weekly(
        _ made: Made, _ title: String, start: String, guests: [String] = [testCalendar, "alice@example.com"], meet: Bool = false
    ) async throws -> [String] {
        let event = try await google.create(
            made, title, start: at(start, la),
            edit {
                $0.startZone = TimeZone(identifier: self.la)
                $0.recurrence = ["RRULE:FREQ=WEEKLY;COUNT=3"]
                $0.guests = guests
                $0.meet = meet
            })
        let instances = try await google.items(google.eventPath(event.id) + "/instances").compactMap { $0["id"] as? String }
        try #require(instances.count == 3)
        return [event.id] + instances
    }

    func answer(_ id: String) async throws -> String? {
        try await attendee(id, testCalendar)?["responseStatus"] as? String
    }

    @Test func aDeletedEventListsAsDeletedAndRestoreBringsItBack() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e restore", start: at("2032-03-02 09:00", la))
            let window = (from: at("2032-03-02", la), to: at("2032-03-03", la))
            try await google.moneta.events.delete(event.id, in: testCalendar)
            await rejects(410) { try await change(event.id, edit { $0.title = "x" }) }
            let trash = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.contains { $0.id == event.id && $0.status == "cancelled" })
            #expect(try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to).isEmpty)

            let restored = try await google.moneta.events.restore(event.id, in: testCalendar)
            #expect(restored.status == "confirmed")
            #expect(try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to).map(\.id) == [event.id])
        }
    }

    @Test func aDeletedInstanceIsRestoredAndItsSeriesIsWholeAgain() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e restore series", start: "2032-03-09 09:00")
            let window = (from: at("2032-03-09", la), to: at("2032-03-30", la))
            try await google.moneta.events.delete(ids[2], in: testCalendar)
            #expect(try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to).map(\.id) == [ids[1], ids[3]])
            let trash = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.filter { $0.recurringEventId == ids[0] && $0.status == "cancelled" }.map(\.id) == [ids[2]])

            _ = try await google.moneta.events.restore(ids[2], in: testCalendar)
            #expect(try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to).map(\.id) == Array(ids[1...3]))
        }
    }

    @Test func restoringAnInstanceOfADeletedSeriesBringsBackTheWholeSeries() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e restore deleted series", start: "2032-07-06 09:00")
            let window = (from: at("2032-07-06", la), to: at("2032-07-27", la))
            try await google.moneta.events.delete(ids[0], in: testCalendar)
            func live() async throws -> [String] {
                try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to).filter { $0.recurringEventId == ids[0] }.map(\.id)
            }
            #expect(try await live().isEmpty)
            let trash = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.filter { $0.recurringEventId == ids[0] && $0.status == "cancelled" }.map(\.id) == Array(ids[1...3]))

            let restored = try await google.moneta.events.restore(ids[2], in: testCalendar)
            #expect(restored.id == ids[0] && restored.status == "confirmed")
            #expect(value(try await google.event(ids[0]), "status") == "confirmed")
            #expect(try await live() == Array(ids[1...3]))
        }
    }

    @Test func duplicateCopiesTheEventAsANewOneWithoutItsIdentityOrMeetLink() async throws {
        try await google.scoped { made in
            let original = try await google.create(
                made, "Moneta e2e original", start: at("2032-04-06 14:00", la),
                edit {
                    $0.location = "Room 9"; $0.description = "notes"; $0.colorId = "5"; $0.guests = [testCalendar, "alice@example.com"]; $0.meet = true
                })
            _ = try await google.moneta.events.respond(to: original.id, in: testCalendar, .accepted, comment: "see you")
            let source = try await google.event(original.id)
            #expect(source["hangoutLink"] != nil)
            #expect(try await answer(original.id) == "accepted")

            let copy = try await google.moneta.events.duplicate(original.id, in: testCalendar)
            await made.add(copy.id)
            let stored = try await google.event(copy.id)
            #expect(copy.id != original.id)
            #expect(value(stored, "iCalUID") != value(source, "iCalUID"))
            for key in ["summary", "location", "description", "colorId"] { #expect(value(stored, key) == value(source, key)) }
            #expect(value(stored, "start", "dateTime") == "2032-04-06T14:00:00-07:00")
            #expect(try await emails(copy.id) == [testCalendar, "alice@example.com"].sorted())
            #expect(try await answer(copy.id) == "needsAction")
            #expect(try await attendee(copy.id, testCalendar)?["comment"] == nil)
            let link = try #require(stored["hangoutLink"] as? String)
            #expect(link.hasPrefix("https://meet.google.com/") && link != value(source, "hangoutLink"))

            try await google.moneta.events.delete(copy.id, in: testCalendar)
            await rejects(410) { try await google.moneta.events.duplicate(copy.id, in: testCalendar) }
            await rejects(404) { try await google.moneta.events.duplicate("nonexistent", in: testCalendar) }
        }
    }

    @Test func duplicatingOneInstanceMakesASingleEventAtThatTime() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e duplicate instance", start: "2032-04-13 09:00")
            let copy = try await google.moneta.events.duplicate(ids[2], in: testCalendar)
            await made.add(copy.id)
            let stored = try await google.event(copy.id)
            #expect(value(stored, "start", "dateTime") == "2032-04-20T09:00:00-07:00")
            #expect(stored["recurringEventId"] == nil && stored["recurrence"] == nil)
            let again = try await google.moneta.events.duplicate(ids[2], in: testCalendar, to: testCalendar)
            await made.add(again.id)
            #expect(again.id != copy.id && again.calendar == testCalendar)
        }
    }

    @Test func declinedEventsAreHiddenFromListAndSearchUnlessAsked() async throws {
        try await google.scoped { made in
            let declined = try await google.create(
                made, "Moneta e2e declined", start: at("2032-05-04 09:00", la), edit { $0.guests = [testCalendar]; $0.meet = false })
            let kept = try await google.create(
                made, "Moneta e2e declined kept", start: at("2032-05-04 11:00", la), edit { $0.guests = [testCalendar]; $0.meet = false })
            _ = try await google.moneta.events.respond(to: declined.id, in: testCalendar, .declined)
            let window = (from: at("2032-05-04", la), to: at("2032-05-05", la))
            let listed = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to, showDeclined: false)
            #expect(listed.map(\.id) == [kept.id])
            let shown = try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to)
            #expect(shown.map(\.id) == [declined.id, kept.id])
        }
    }

    @Test func guestsGetAMeetLinkWhenTheAccountAddsOneAutomatically() async throws {
        let setting = try await google.get("users/me/settings/autoAddHangouts")
        let automatic = value(setting, "value") == "true"
        try await google.scoped { made in
            func linked(_ id: String) async throws -> Bool { try await google.event(id)["hangoutLink"] != nil }
            let created = try await google.create(
                made, "Moneta e2e auto meet", start: at("2032-05-11 09:00", la), edit { $0.guests = ["alice@example.com"] })
            #expect(try await linked(created.id) == automatic)

            let declined = try await google.create(
                made, "Moneta e2e no meet", start: at("2032-05-11 11:00", la), edit { $0.guests = ["alice@example.com"]; $0.meet = false })
            #expect(try await !linked(declined.id))

            let plain = try await google.create(made, "Moneta e2e later guest", start: at("2032-05-11 13:00", la))
            #expect(try await !linked(plain.id))
            _ = try await change(plain.id, edit { $0.guests = ["alice@example.com"] })
            #expect(try await linked(plain.id) == automatic)
        }
    }

    @Test func aZoomEventShowsItsVideoLinkAndKeepsItWhenGuestsJoin() async throws {
        try await google.scoped { made in
            let body = """
                {"summary":"Moneta e2e zoom","start":{"dateTime":"2032-05-18T09:00:00-07:00","timeZone":"America/Los_Angeles"},
                "end":{"dateTime":"2032-05-18T10:00:00-07:00","timeZone":"America/Los_Angeles"},
                "conferenceData":{"conferenceSolution":{"key":{"type":"addOn"},"name":"Zoom"},"conferenceId":"123",
                "entryPoints":[{"entryPointType":"video","uri":"https://zoom.us/j/123"}]}}
                """
            let reply = try await google.call("POST", google.eventPath() + "?conferenceDataVersion=1&sendUpdates=none", body: body)
            let id = try #require(reply.object["id"] as? String)
            await made.add(id)
            #expect(reply.object["hangoutLink"] == nil)

            let event = try await google.moneta.events.event(id, in: testCalendar)
            #expect(event.hangoutLink == nil && event.videoLink == "https://zoom.us/j/123")
            #expect(try await google.moneta.events.meetLink(of: id, in: testCalendar) == "https://zoom.us/j/123")

            _ = try await change(id, edit { $0.guests = ["alice@example.com"] })
            let stored = try await google.event(id)
            #expect(stored["hangoutLink"] == nil)
            #expect(value(stored, "conferenceData", "conferenceId") == "123")
        }
    }

    @Test func respondingToARepeatingInviteCanChangeOneFollowingOrAllEvents() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e respond scope", start: "2032-06-08 09:00")
            let start = try await answer(ids[1])
            _ = try await google.moneta.events.respond(to: ids[1], in: testCalendar, .accepted, comment: "mine")
            _ = try await google.moneta.events.respond(to: ids[3], in: testCalendar, .tentative)

            let shown = try await google.moneta.events.respond(to: ids[2], in: testCalendar, scope: .following, .declined)
            #expect(shown.id == ids[2])
            #expect(try await answer(ids[1]) == "accepted")
            #expect(try await attendee(ids[1], testCalendar)?["comment"] as? String == "mine")
            #expect(try await answer(ids[2]) == "declined")
            #expect(try await answer(ids[3]) == "declined")
            _ = try await google.moneta.events.respond(to: ids[1], in: testCalendar, .needsAction)
            #expect(try await answer(ids[1]) == start)

            _ = try await google.moneta.events.respond(to: ids[2], in: testCalendar, scope: .this, .accepted, comment: "only this")
            #expect(try await answer(ids[2]) == "accepted")
            #expect(try await answer(ids[3]) == "declined")
            #expect(try await answer(ids[1]) == start)
            #expect(try await attendee(ids[2], testCalendar)?["comment"] as? String == "only this")

            let master = try await google.moneta.events.respond(to: ids[3], in: testCalendar, scope: .all, .tentative)
            #expect(master.id == ids[0])
            for id in ids { #expect(try await answer(id) == "tentative") }
        }
    }

    @Test func respondingToAnEndlessSeriesFollowingAnswersEveryLaterInstance() async throws {
        try await google.scoped { made in
            let event = try await google.create(
                made, "Moneta e2e respond endless", start: at("2032-06-29 09:00", la),
                edit {
                    $0.startZone = TimeZone(identifier: self.la); $0.recurrence = ["RRULE:FREQ=WEEKLY"]
                    $0.guests = [testCalendar, "alice@example.com"]; $0.meet = false
                })
            let first = try await google.get(google.eventPath(event.id) + "/instances?maxResults=3")["items"].flatMap { $0 as? [Object] }?.compactMap { $0["id"] as? String } ?? []
            _ = try await google.moneta.events.respond(to: first[1], in: testCalendar, scope: .following, .declined)
            let later = try await google.items(google.eventPath(event.id) + "/instances?timeMin=2034-08-01T00:00:00Z&timeMax=2034-08-20T00:00:00Z")
            try #require(!later.isEmpty)
            for item in later { #expect(try await answer(try #require(item["id"] as? String)) == "declined") }
            #expect(try await answer(first[0]) == "needsAction")
            #expect(try await answer(first[1]) == "declined")
        }
    }

    @Test func oneInstanceCannotMoveToAnotherCalendar() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e move instance", start: "2032-06-15 09:00")
            let before = try await google.stable(ids[2])
            let error = try await #require(throws: HTTPError.self) {
                try await change(ids[2], edit { $0.calendar = "somewhere@group.calendar.google.com"; $0.title = "Moneta e2e moved" })
            }
            #expect(error.status == 400 && error.message.contains("--scope all"))
            #expect(try await changes(ids[2], since: before) == [])
            #expect(try await google.items(google.eventPath(ids[0]) + "/instances").count == 3)
        }
    }

    @Test func importKeepsGuestsAnOrganizerAndRemindersAndExportWritesThemBack() async throws {
        try await google.scoped { made in
            let uid = "moneta-e2e-\(UUID().uuidString)@example.com"
            let text = """
                BEGIN:VCALENDAR\r
                VERSION:2.0\r
                BEGIN:VEVENT\r
                UID:\(uid)\r
                DTSTART;TZID=America/Los_Angeles:20320622T090000\r
                DTEND;TZID=America/Los_Angeles:20320622T100000\r
                SUMMARY:Moneta e2e imported guests\r
                ORGANIZER;CN="Jane Doe":mailto:jane@example.com\r
                ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED:mailto:\(testCalendar)\r
                ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=DECLINED;CN=Sam:mailto:sam@example.com\r
                ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION:mailto:pat@example.com\r
                BEGIN:VALARM\r
                ACTION:EMAIL\r
                TRIGGER:-PT1H30M\r
                END:VALARM\r
                BEGIN:VALARM\r
                ACTION:DISPLAY\r
                TRIGGER:-P1D\r
                END:VALARM\r
                END:VEVENT\r
                END:VCALENDAR\r

                """
            let imported = try await google.moneta.events.importICS(text, into: testCalendar)
            await made.add(imported[0].id)
            let stored = try await google.event(imported[0].id)
            #expect(value(stored, "organizer", "email") == testCalendar)
            #expect(try await emails(imported[0].id) == [testCalendar, "pat@example.com", "sam@example.com"].sorted())
            #expect(try await attendee(imported[0].id, "sam@example.com")?["responseStatus"] as? String == "declined")
            let reminders = try #require(stored["reminders"] as? Object)
            #expect(reminders["useDefault"] as? Bool == false)
            let overrides = try #require(reminders["overrides"] as? [Object]).map { "\($0["method"] ?? ""):\($0["minutes"] ?? "")" }
            #expect(overrides.sorted() == ["email:90", "popup:1440"])

            let window = (from: at("2032-06-22", la), to: at("2032-06-23", la))
            let exported = try ICS.format(try await google.moneta.events.list(in: [testCalendar], from: window.from, to: window.to))
                .replacingOccurrences(of: "\r\n ", with: "")
            #expect(exported.contains("ORGANIZER;CN=\"Moneta test\":mailto:\(testCalendar)\r\n"))
            #expect(exported.contains("ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=DECLINED;CN=\"Sam\":mailto:sam@example.com\r\n"))
            #expect(exported.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=\"Moneta test\":mailto:\(testCalendar)\r\n"))
        }
    }

    @Test func aLeapDayRuleRepeatsOnTheLastDayOfFebruary() async throws {
        try await google.scoped { made in
            let day = try await google.create(
                made, "Moneta e2e leap day", start: at("2032-02-29", la),
                edit { $0.allDay = true; $0.startZone = TimeZone(identifier: self.la); $0.recurrence = ["RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1;COUNT=3"] })
            let starts = try await google.items(google.eventPath(day.id) + "/instances").compactMap { value($0, "start", "date") }
            #expect(starts == ["2032-02-29", "2033-02-28", "2034-02-28"])
        }
    }

    @Test func searchFiltersMatchTheGuestsPlaceAndTextGoogleHolds() async throws {
        try await google.scoped { made in
            let token = "zebrafish\(Int.random(in: 100_000...999_999))"
            let plan = try await google.create(
                made, "Moneta e2e \(token) plan", start: at("2041-05-06 09:00", la),
                edit { $0.guests = ["Alice.Filter@example.com"]; $0.meet = false; $0.location = "Room Ünï 9" })
            _ = try await google.create(
                made, "Moneta e2e \(token) retro", start: at("2041-05-06 11:00", la),
                edit { $0.guests = ["bob.filter@example.com"]; $0.meet = false; $0.location = "Hall"; $0.description = "SecretWord inside" })
            let events = try await google.moneta.events.list(in: [testCalendar], from: at("2041-05-06", la), to: at("2041-05-07", la), matching: token)

            #expect(events.count == 2)
            #expect(events.filter { $0.matches(who: "ALICE.filter") }.map(\.id) == [plan.id])
            #expect(events.filter { $0.matches(place: "room UNI") }.map(\.id) == [plan.id])
            #expect(events.filter { $0.matches(without: "secretword") }.map(\.id) == [plan.id])
        }
    }
}
