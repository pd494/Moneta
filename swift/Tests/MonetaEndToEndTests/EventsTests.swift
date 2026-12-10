import Foundation
import Testing

@testable import Moneta

actor Made {
    var ids: [String] = []

    func add(_ id: String) { ids.append(id) }
}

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
    let testCalendar = "c02b2cda2eb0eb7c6f918b8fd082d5464f21f7c4ecb163690d201fb3fbd156e6@group.calendar.google.com"
    let holidays = "en.usa#holiday@group.v.calendar.google.com"
    let ny = "America/New_York"
    let la = "America/Los_Angeles"

    init() async throws {
        google = try await Google()
    }

    func path(_ id: String? = nil, calendar: String? = nil) -> String {
        "calendars/\(google.moneta.segment(calendar ?? testCalendar))/events" + (id.map { "/\(google.moneta.segment($0))" } ?? "")
    }

    func raw(_ id: String, in zone: String? = nil) async throws -> Object {
        try await google.get(path(id) + (zone.map { "?timeZone=\(google.moneta.segment($0))" } ?? ""))
    }

    func stable(_ id: String) async throws -> NSDictionary {
        var object = try await raw(id)
        for key in ["etag", "updated", "sequence"] { object[key] = nil }
        return NSDictionary(dictionary: object)
    }

    func changes(_ id: String, since before: NSDictionary) async throws -> [String] {
        let after = try await stable(id)
        var keys: [String] = []
        for case let key as String in Set(before.allKeys.map { "\($0)" } + after.allKeys.map { "\($0)" }) {
            if !(before[key] as AnyObject).isEqual(after[key]) { keys.append("\(key): \(String(describing: before[key])) -> \(String(describing: after[key]))") }
        }
        return keys.sorted()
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
        for id in await made.ids { _ = try? await google.call("DELETE", path(id) + "?sendUpdates=none") }
    }

    func create(_ made: Made, _ title: String, start: Date, _ edit: EventEdit = EventEdit()) async throws -> Event {
        var edit = edit
        edit.title = title
        edit.start = start
        let event = try await google.moneta.createEvent(in: testCalendar, edit)
        await made.add(event.id)
        return event
    }

    func change(_ id: String, _ edit: EventEdit) async throws -> Event {
        try await google.moneta.editEvent(id, in: testCalendar, edit)
    }

    @Test func aTimedEventIsStoredWithItsZoneAndDefaultLength() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e timed", start: at("2027-02-02 09:00", la), edit { $0.location = "Room 4" })
            let stored = try await raw(event.id)
            #expect(value(stored, "summary") == "Moneta e2e timed")
            #expect(value(stored, "location") == "Room 4")
            #expect(value(stored, "start", "timeZone") == la)
            #expect(value(stored, "start", "dateTime") == "2027-02-02T09:00:00-08:00")
            #expect(value(stored, "end", "dateTime") == "2027-02-02T10:00:00-08:00")
        }
    }

    @Test func eventsAcrossTheMarchAndNovemberDSTChanges() async throws {
        try await scoped { made in
            let spring = try await create(
                made, "Moneta e2e spring", start: at("2027-03-13 23:00", ny),
                edit { $0.end = at("2027-03-14 04:00", ny); $0.startZone = TimeZone(identifier: ny); $0.endZone = TimeZone(identifier: ny) })
            let storedSpring = try await raw(spring.id, in: ny)
            #expect(value(storedSpring, "start", "dateTime") == "2027-03-13T23:00:00-05:00")
            #expect(value(storedSpring, "end", "dateTime") == "2027-03-14T04:00:00-04:00")
            #expect(value(storedSpring, "start", "timeZone") == ny)

            let fall = try await create(
                made, "Moneta e2e fall", start: at("2027-11-07 00:30", ny),
                edit { $0.end = at("2027-11-07 03:30", ny); $0.startZone = TimeZone(identifier: ny) })
            let storedFall = try await raw(fall.id, in: ny)
            #expect(value(storedFall, "start", "dateTime") == "2027-11-07T00:30:00-04:00")
            #expect(value(storedFall, "end", "dateTime") == "2027-11-07T03:30:00-05:00")

            let before = try await stable(spring.id)
            _ = try await change(spring.id, edit { $0.start = at("2027-03-20 23:00", self.ny) })
            let moved = try await raw(spring.id, in: ny)
            #expect(value(moved, "start", "dateTime") == "2027-03-20T23:00:00-04:00")
            #expect(value(moved, "end", "dateTime") == "2027-03-21T03:00:00-04:00")
            #expect(value(moved, "end", "timeZone") == ny)
            _ = try await change(spring.id, edit { $0.start = at("2027-03-13 23:00", self.ny) })
            #expect(try await changes(spring.id, since: before) == [])
        }
    }

    @Test func aFlightKeepsDifferentStartAndEndZones() async throws {
        try await scoped { made in
            let flight = try await create(
                made, "Moneta e2e flight", start: at("2027-06-10 22:00", la),
                edit {
                    $0.end = at("2027-06-11 16:00", "Europe/London")
                    $0.startZone = TimeZone(identifier: self.la)
                    $0.endZone = TimeZone(identifier: "Europe/London")
                })
            let stored = try await raw(flight.id)
            #expect(value(stored, "start", "timeZone") == la)
            #expect(value(stored, "end", "timeZone") == "Europe/London")
            #expect(flight.end.zone?.identifier == "Europe/London")

            let before = try await stable(flight.id)
            _ = try await change(flight.id, edit { $0.end = at("2027-06-11 17:00", "Europe/London") })
            let longer = try await raw(flight.id)
            #expect(value(longer, "start", "timeZone") == la)
            #expect(value(longer, "end", "timeZone") == "Europe/London")
            #expect(value(longer, "start", "dateTime") == value(try await raw(flight.id), "start", "dateTime"))
            _ = try await change(flight.id, edit { $0.end = at("2027-06-11 16:00", "Europe/London") })
            #expect(try await changes(flight.id, since: before) == [])
        }
    }

    @Test func anAllDayEventKeepsItsDateInAnyZone() async throws {
        try await scoped { made in
            let tokyo = TimeZone(identifier: "Asia/Tokyo")
            let day = try await create(
                made, "Moneta e2e all-day", start: at("2027-07-04", "Asia/Tokyo"), edit { $0.allDay = true; $0.startZone = tokyo })
            let stored = try await raw(day.id)
            #expect(value(stored, "start", "date") == "2027-07-04")
            #expect(value(stored, "end", "date") == "2027-07-05")
            #expect(value(stored, "start", "dateTime") == nil)
            let shown = try await google.moneta.event(day.id, in: testCalendar)
            #expect(shown.start.isDay)
        }
    }

    @Test func aMultiDayAllDayEventStoresAnExclusiveEnd() async throws {
        try await scoped { made in
            let trip = try await create(
                made, "Moneta e2e trip", start: at("2027-07-10", la), edit { $0.allDay = true; $0.end = at("2027-07-13", self.la) })
            #expect(value(try await raw(trip.id), "end", "date") == "2027-07-13")
            let before = try await stable(trip.id)
            _ = try await change(trip.id, edit { $0.start = at("2027-07-20", self.la) })
            let moved = try await raw(trip.id)
            #expect(value(moved, "start", "date") == "2027-07-20")
            #expect(value(moved, "end", "date") == "2027-07-23")
            _ = try await change(trip.id, edit { $0.start = at("2027-07-10", self.la) })
            #expect(try await changes(trip.id, since: before) == [])
        }
    }

    @Test func anEventEndingAtMidnightStaysOneDayWhenItBecomesAllDay() async throws {
        try await scoped { made in
            let evening = try await create(
                made, "Moneta e2e midnight", start: at("2027-05-01 20:00", la), edit { $0.end = at("2027-05-02 00:00", self.la) })
            #expect(value(try await raw(evening.id), "end", "dateTime") == "2027-05-02T00:00:00-07:00")
            let before = try await stable(evening.id)
            _ = try await change(evening.id, edit { $0.allDay = true })
            let allDay = try await raw(evening.id)
            #expect(value(allDay, "start", "date") == "2027-05-01")
            #expect(value(allDay, "end", "date") == "2027-05-02")
            #expect(value(allDay, "start", "dateTime") == nil)
            _ = try await change(
                evening.id, edit { $0.allDay = false; $0.start = at("2027-05-01 20:00", self.la); $0.end = at("2027-05-02 00:00", self.la) })
            #expect(try await changes(evening.id, since: before) == [])
        }
    }

    @Test func draggingTimedToAllDayAndBackLeavesGoogleUnchanged() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e drag", start: at("2027-08-02 14:00", la))
            let before = try await stable(event.id)
            _ = try await change(event.id, edit { $0.allDay = true })
            let allDay = try await raw(event.id)
            #expect(value(allDay, "start", "date") == "2027-08-02")
            #expect(value(allDay, "end", "date") == "2027-08-03")
            _ = try await change(event.id, edit { $0.allDay = false; $0.start = at("2027-08-02 14:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])

            let shorter = try await change(event.id, edit { $0.allDay = true })
            #expect(shorter.start.isDay)
            let timed = try await change(event.id, edit { $0.allDay = false; $0.start = at("2027-08-02 09:00", self.la); $0.length = 30 })
            #expect(value(try await raw(timed.id), "end", "dateTime") == "2027-08-02T09:30:00-07:00")
        }
    }

    @Test func draggingAnEdgeChangesOnlyTheStartOrOnlyTheEnd() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e edge", start: at("2027-08-03 09:00", la))
            let before = try await stable(event.id)
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 08:15", self.la); $0.keepEnd = true })
            var stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-03T08:15:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-03T10:00:00-07:00")
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 09:00", self.la); $0.keepEnd = true })
            #expect(try await changes(event.id, since: before) == [])

            _ = try await change(event.id, edit { $0.end = at("2027-08-03 10:45", self.la) })
            stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-03T09:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-03T10:45:00-07:00")
            _ = try await change(event.id, edit { $0.end = at("2027-08-03 10:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func draggingTheEndAcrossMidnightMakesAMultiDayEvent() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e overnight", start: at("2027-08-04 22:00", la))
            _ = try await change(event.id, edit { $0.end = at("2027-08-05 02:00", self.la) })
            let stored = try await raw(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-04T22:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-05T02:00:00-07:00")
            _ = try await change(event.id, edit { $0.allDay = true })
            let allDay = try await raw(event.id)
            #expect(value(allDay, "start", "date") == "2027-08-04")
            #expect(value(allDay, "end", "date") == "2027-08-06")
        }
    }

    @Test func movingToAnotherDayKeepsTheLengthAndMovingBackRestoresIt() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e move", start: at("2027-09-01 10:00", la), edit { $0.length = 90 })
            let before = try await stable(event.id)
            _ = try await change(event.id, edit { $0.start = at("2027-09-03 15:30", self.la) })
            let moved = try await raw(event.id)
            #expect(value(moved, "start", "dateTime") == "2027-09-03T15:30:00-07:00")
            #expect(value(moved, "end", "dateTime") == "2027-09-03T17:00:00-07:00")
            _ = try await change(event.id, edit { $0.start = at("2027-09-01 10:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func unicodeAndALongDescriptionSurvive() async throws {
        try await scoped { made in
            let title = "Moneta e2e 日本語 🎉 Ünïcödé עברית"
            let long = String(repeating: "word 語 ", count: 1200).prefix(8000)
            let event = try await create(made, title, start: at("2027-10-01 09:00", la), edit { $0.description = String(long) })
            let stored = try await raw(event.id)
            #expect(value(stored, "summary") == title)
            #expect(value(stored, "description") == String(long))
            #expect(value(stored, "description")?.count == 8000)
        }
    }

    @Test func anEmptyLocationClearsItWithNull() async throws {
        try await scoped { made in
            let event = try await create(
                made, "Moneta e2e clear", start: at("2027-10-02 09:00", la), edit { $0.location = "Room 4"; $0.description = "notes" })
            #expect(value(try await raw(event.id), "location") == "Room 4")
            _ = try await change(event.id, edit { $0.location = ""; $0.description = "" })
            let stored = try await raw(event.id)
            #expect(stored["location"] == nil)
            #expect(stored["description"] == nil)
            #expect(value(stored, "summary") == "Moneta e2e clear")
        }
    }

    @Test func wrongIDsAndOtherCalendarsAnswerNotFound() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e ids", start: at("2027-10-03 09:00", la))
            let attempts: [() async throws -> Void] = [
                { _ = try await google.moneta.event("nosuchevent", in: testCalendar) },
                { _ = try await google.moneta.event(event.id, in: "primary") },
                { _ = try await change("nosuchevent", edit { $0.title = "x" }) },
                { try await google.moneta.deleteEvent("nosuchevent", in: testCalendar) },
            ]
            for attempt in attempts {
                let error = try await #require(throws: HTTPError.self) { try await attempt() }
                #expect(error.status == 404)
            }
            let hidden = try await google.call("GET", path(event.id, calendar: "primary"))
            #expect(hidden.status == 404)
        }
    }

    @Test func aReadOnlyCalendarRefusesWrites() async throws {
        let error = try await #require(throws: HTTPError.self) {
            try await google.moneta.createEvent(
                in: holidays, edit { $0.title = "Moneta e2e refused"; $0.start = at("2027-10-04 09:00", la) })
        }
        #expect(error.status == 403)
    }

    @Test func deletingAnEventRemovesItFromTheWindow() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e delete", start: at("2027-10-05 09:00", la))
            try await google.moneta.deleteEvent(event.id, in: testCalendar)
            #expect(value(try await raw(event.id), "status") == "cancelled")
            let window = try await google.moneta.events(in: [testCalendar], from: at("2027-10-05", la), to: at("2027-10-06", la))
            #expect(!window.contains { $0.id == event.id })
        }
    }

    @Test func quickAddReadsASentence() async throws {
        try await scoped { made in
            let lunch = try await google.moneta.quickAdd("Moneta e2e Lunch with Sam tomorrow 1pm", in: testCalendar, EventEdit())
            await made.add(lunch.id)
            let stored = try await raw(lunch.id)
            #expect(value(stored, "summary") == "Moneta e2e Lunch with Sam")
            let tomorrow = Calendar.gregorian(TimeZone(identifier: la)!).adding(days: 1, to: .now)
            let expected = tomorrow.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: la)!).year().month().day())
            #expect(value(stored, "start", "dateTime")?.hasPrefix(expected + "T13:00:00") == true)

            let trip = try await google.moneta.quickAdd(
                "Moneta e2e Trip Friday to Sunday", in: testCalendar, edit { $0.location = "Lisbon" })
            await made.add(trip.id)
            let storedTrip = try await raw(trip.id)
            #expect(value(storedTrip, "location") == "Lisbon")
            let first = try #require(value(storedTrip, "start", "date"))
            let last = try #require(value(storedTrip, "end", "date"))
            let calendar = Calendar.gregorian(.gmt)
            let weekday = { (day: String) in calendar.component(.weekday, from: at(day, "GMT")) }
            #expect(weekday(first) == 6)
            #expect(weekday(last) == 2)
        }
    }

    @Test func searchFindsTheEventGoogleFinds() async throws {
        try await scoped { made in
            let token = "zebrafish\(Int.random(in: 100_000...999_999))"
            let event = try await create(made, "Moneta e2e \(token)", start: at("2027-10-06 09:00", la))
            let found = try await google.moneta.events(in: [testCalendar], matching: token)
            #expect(found.map(\.id) == [event.id])
            let listed = try await google.get(path() + "?q=\(token)")
            #expect((listed["items"] as? [Object])?.compactMap { $0["id"] as? String } == [event.id])
            #expect(try await google.moneta.events(in: [testCalendar], matching: "nosuchword\(token)").isEmpty)
        }
    }

    @Test func listingAWindowMatchesGoogle() async throws {
        try await scoped { made in
            let day = try await create(made, "Moneta e2e window day", start: at("2027-10-07", la), edit { $0.allDay = true })
            let timed = try await create(made, "Moneta e2e window timed", start: at("2027-10-07 15:00", la))
            let window = (from: at("2027-10-07", la), to: at("2027-10-08", la))
            let ours = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to)
            #expect(ours.map(\.id) == [day.id, timed.id])
            let query = "?singleEvents=true&timeMin=\(google.moneta.segment(window.from.formatted(.iso8601)))&timeMax=\(google.moneta.segment(window.to.formatted(.iso8601)))"
            let theirs = try await google.get(path() + query)
            #expect((theirs["items"] as? [Object])?.compactMap { $0["id"] as? String }.sorted() == [day.id, timed.id].sorted())
            let selected = try await google.moneta.events(in: [], from: window.from, to: window.to)
            #expect(selected.contains { $0.id == timed.id && $0.calendar == testCalendar })
        }
    }

    @Test func importKeepsTheZoneAndRunningItTwiceUpdatesInsteadOfDuplicating() async throws {
        try await scoped { made in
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
                BEGIN:VEVENT\r
                UID:day-\(uid)\r
                DTSTART;VALUE=DATE:20271102\r
                DTEND;VALUE=DATE:20271104\r
                SUMMARY:Moneta e2e imported day\r
                RRULE:FREQ=DAILY;COUNT=2\r
                END:VEVENT\r
                END:VCALENDAR\r

                """
            }
            let first = try await google.moneta.importEvents(calendar("Moneta e2e imported"), into: testCalendar)
            for event in first { await made.add(event.id) }
            let stored = try await raw(first[0].id)
            #expect(value(stored, "start", "timeZone") == ny)
            #expect(value(try await raw(first[0].id, in: ny), "start", "dateTime") == "2027-11-01T09:00:00-04:00")
            #expect(value(stored, "iCalUID") == uid)
            let day = try await raw(first[1].id)
            #expect(value(day, "start", "date") == "2027-11-02")
            #expect(value(day, "end", "date") == "2027-11-04")
            #expect((day["recurrence"] as? [String]) == ["RRULE:FREQ=DAILY;COUNT=2"])

            let second = try await google.moneta.importEvents(calendar("Moneta e2e imported again"), into: testCalendar)
            #expect(second.map(\.id) == first.map(\.id))
            let listing = try await google.get(path() + "?iCalUID=\(google.moneta.segment(uid))")
            #expect((listing["items"] as? [Object])?.count == 1)
            #expect(value(try await raw(first[0].id), "summary") == "Moneta e2e imported again")
        }
    }

    @Test func exportWritesWhatGoogleStores() async throws {
        try await scoped { made in
            let event = try await create(
                made, "Moneta e2e export, ; \n line", start: at("2027-11-02 09:00", ny),
                edit { $0.startZone = TimeZone(identifier: self.ny); $0.location = "Café 🎉" })
            let day = try await create(made, "Moneta e2e export day", start: at("2027-11-03", la), edit { $0.allDay = true })
            let window = (from: at("2027-11-02", ny), to: at("2027-11-04", ny))
            let text = formatICalendar(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to))
            #expect(text.contains("UID:" + (value(try await raw(event.id), "iCalUID") ?? "")))
            #expect(text.contains("DTSTART;TZID=America/New_York:20271102T090000\r\n"))
            #expect(text.contains("DTEND;TZID=America/New_York:20271102T100000\r\n"))
            #expect(text.contains("SUMMARY:Moneta e2e export\\, \\; \\n line\r\n"))
            #expect(text.contains("DTSTART;VALUE=DATE:20271103\r\n"))
            #expect(text.contains("DTEND;VALUE=DATE:20271104\r\n"))
            _ = day
        }
    }

    @Test func oneInstanceOfARepeatingEventCanBeEditedAndDeleted() async throws {
        try await scoped { made in
            let series = try await google.moneta.importEvents(
                "BEGIN:VEVENT\nUID:moneta-e2e-\(UUID().uuidString)@example.com\nDTSTART;TZID=America/Los_Angeles:20271201T090000\n"
                    + "DTEND;TZID=America/Los_Angeles:20271201T100000\nSUMMARY:Moneta e2e series\nRRULE:FREQ=DAILY;COUNT=3\nEND:VEVENT\n",
                into: testCalendar)[0]
            await made.add(series.id)
            #expect(series.recurrence == ["RRULE:FREQ=DAILY;COUNT=3"])
            let window = try await google.moneta.events(in: [testCalendar], from: at("2027-12-01", la), to: at("2027-12-05", la))
            #expect(window.count == 3)
            let instance = window[1]
            #expect(instance.recurringEventId == series.id)
            #expect(instance.originalStartTime != nil)

            let before = try await stable(series.id)
            _ = try await change(instance.id, edit { $0.title = "Moneta e2e one only"; $0.start = at("2027-12-02 11:00", self.la) })
            let storedInstance = try await raw(instance.id)
            #expect(value(storedInstance, "summary") == "Moneta e2e one only")
            #expect(value(storedInstance, "recurringEventId") == series.id)
            #expect(value(storedInstance, "start", "dateTime") == "2027-12-02T11:00:00-08:00")
            #expect(try await changes(series.id, since: before) == [])

            try await google.moneta.deleteEvent(window[2].id, in: testCalendar)
            #expect(value(try await raw(window[2].id), "status") == "cancelled")
            let remaining = try await google.moneta.events(in: [testCalendar], from: at("2027-12-01", la), to: at("2027-12-05", la))
            #expect(remaining.map(\.id) == [window[0].id, instance.id])
            #expect(try await google.moneta.event(series.id, in: testCalendar).recurrence == ["RRULE:FREQ=DAILY;COUNT=3"])
        }
    }

    @Test func anEventMovesToAnotherCalendar() async throws {
        var other: String?
        for entry in try await google.moneta.calendars() where entry.summary == "Moneta e2e" && entry.accessRole == .owner {
            other = entry.id
        }
        guard let other else {
            try Test.cancel("no \"Moneta e2e\" calendar exists to move events to")
        }
        try await scoped { made in
            let event = try await create(made, "Moneta e2e moving", start: at("2027-10-08 09:00", la))
            let moved = try await change(event.id, edit { $0.calendar = other })
            #expect(moved.calendar == other)
            #expect(try await google.call("GET", path(event.id, calendar: other)).status == 200)
            #expect(value(try await raw(event.id), "status") == "cancelled")
            _ = try await google.call("DELETE", path(event.id, calendar: other) + "?sendUpdates=none")
        }
    }

    func starts(of uid: String) async throws -> [String] {
        var starts: [String] = []
        for item in try await google.items(path() + "?singleEvents=true&orderBy=startTime&iCalUID=\(google.moneta.segment(uid))") {
            starts.append(value(item, "start", "dateTime") ?? value(item, "start", "date") ?? "")
        }
        return starts
    }

    @Test func exportOfASeriesKeepsItsDeletedAndMovedInstances() async throws {
        try await scoped { made in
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
            let series = try await google.moneta.importEvents(daily, into: testCalendar)[0]
            await made.add(series.id)
            let instances = try await google.moneta.events(in: [testCalendar], from: at("2032-03-01", la), to: at("2032-03-06", la))
                .filter { $0.recurringEventId == series.id }
            _ = try await change(instances[1].id, edit { $0.start = at("2032-03-02 11:00", self.la) })
            try await google.moneta.deleteEvent(instances[2].id, in: testCalendar)
            let before = try await starts(of: uid)
            #expect(before == ["2032-03-01T09:00:00-08:00", "2032-03-02T11:00:00-08:00", "2032-03-04T09:00:00-08:00"])

            let mine = try await google.moneta.events(in: [testCalendar], deleted: true).filter { $0.iCalUID == uid }
            let text = formatICalendar(mine)
            #expect(text.contains("EXDATE;TZID=America/Los_Angeles:20320303T090000\r\n"))
            #expect(text.contains("RECURRENCE-ID;TZID=America/Los_Angeles:20320302T090000\r\n"))

            let copyUID = "moneta-e2e-\(UUID().uuidString)@example.com"
            let copy = try await google.moneta.importEvents(text.replacingOccurrences(of: uid, with: copyUID), into: testCalendar)
            await made.add(copy[0].id)
            #expect(try await starts(of: copyUID) == before)
        }
    }

    @Test func anImportedCancelledInstanceIsACancelledException() async throws {
        try await scoped { made in
            let uid = "moneta-e2e-\(UUID().uuidString)@example.com"
            let text = """
                BEGIN:VEVENT\r
                UID:\(uid)\r
                DTSTART;TZID=America/Los_Angeles:20320405T090000\r
                DTEND;TZID=America/Los_Angeles:20320405T100000\r
                SUMMARY:Moneta e2e cancelled instance\r
                RRULE:FREQ=DAILY;COUNT=3\r
                END:VEVENT\r
                BEGIN:VEVENT\r
                UID:\(uid)\r
                RECURRENCE-ID;TZID=America/Los_Angeles:20320406T090000\r
                DTSTART;TZID=America/Los_Angeles:20320406T090000\r
                DTEND;TZID=America/Los_Angeles:20320406T100000\r
                STATUS:CANCELLED\r
                SUMMARY:Moneta e2e cancelled instance\r
                END:VEVENT\r

                """
            let series = try await google.moneta.importEvents(text, into: testCalendar)[0]
            await made.add(series.id)
            #expect(try await starts(of: uid) == ["2032-04-05T09:00:00-07:00", "2032-04-07T09:00:00-07:00"])
            var cancelled: [Object] = []
            for item in try await google.items(path() + "?showDeleted=true&iCalUID=\(google.moneta.segment(uid))")
            where value(item, "status") == "cancelled" {
                cancelled.append(item)
            }
            #expect(cancelled.count == 1)
            #expect(value(cancelled[0], "recurringEventId") == series.id)
            #expect(value(cancelled[0], "originalStartTime", "dateTime") == "2032-04-06T09:00:00-07:00")
        }
    }

    @Test func aBadFileWritesNothingAndARateLimitedImportCanRunAgain() async throws {
        try await scoped { made in
            let uid = "moneta-e2e-\(UUID().uuidString)@example.com"
            let outlook = #"DTSTART;TZID="(UTC-05:00) Eastern Time (US & Canada)":20320501T090000"#
            func event(_ id: String, _ start: String, _ extra: String = "") -> String {
                "BEGIN:VEVENT\nUID:\(id)-\(uid)\n\(start)\nSUMMARY:Moneta e2e partial\n\(extra)END:VEVENT\n"
            }
            let good = event("one", "DTSTART;TZID=America/Los_Angeles:20320501T090000")
            let error = try await #require(throws: HTTPError.self) {
                try await google.moneta.importEvents(good + event("two", outlook), into: testCalendar)
            }
            #expect(error.message.contains("(UTC-05:00) Eastern Time (US & Canada)"))
            #expect(try await google.items(path() + "?showDeleted=true&iCalUID=\(google.moneta.segment("one-" + uid))").isEmpty)

            let broken = event("two", "DTSTART;TZID=America/Los_Angeles:20320502T090000", "RRULE:FREQ=BOGUS\n")
            let stopped = try await #require(throws: HTTPError.self) {
                try await google.moneta.importEvents(good + broken, into: testCalendar)
            }
            #expect(stopped.message.contains("Imported 1 of 2 events. Run the same import again."))
            let first = try await google.items(path() + "?iCalUID=\(google.moneta.segment("one-" + uid))")
            #expect(first.count == 1)
            await made.add(try #require(value(first[0], "id")))

            let fixed = event("two", "DTSTART;TZID=America/Los_Angeles:20320502T090000")
            let again = try await google.moneta.importEvents(good + fixed, into: testCalendar)
            for event in again { await made.add(event.id) }
            #expect(again[0].id == value(first[0], "id"))
            #expect(try await google.items(path() + "?iCalUID=\(google.moneta.segment("one-" + uid))").count == 1)
            #expect(try await google.items(path() + "?iCalUID=\(google.moneta.segment("two-" + uid))").count == 1)
        }
    }

    @Test func aStartInTheRepeatedHourOfTheFallBackDayLastsRealMinutes() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e repeated hour", start: at("2032-11-07 01:30", la))
            let stored = try await raw(event.id, in: "UTC")
            #expect(value(stored, "start", "dateTime") == "2032-11-07T08:30:00Z")
            #expect(value(stored, "end", "dateTime") == "2032-11-07T09:30:00Z")
            let local = try await raw(event.id)
            #expect(value(local, "start", "timeZone") == la)
            #expect(value(local, "start", "dateTime") == "2032-11-07T01:30:00-07:00")

            let ordinary = try await create(made, "Moneta e2e fall back day", start: at("2032-11-07 03:30", la))
            let after = try await raw(ordinary.id)
            #expect(value(after, "start", "dateTime") == "2032-11-07T03:30:00-08:00")
            #expect(value(after, "end", "dateTime") == "2032-11-07T04:30:00-08:00")
            #expect(value(after, "end", "timeZone") == la)
        }
    }

    @Test func quickAddWithAZoneReadsTheTypedTimeInThatZone() async throws {
        try await scoped { made in
            let paris = TimeZone(identifier: "Europe/Paris")
            let dinner = try await google.moneta.quickAdd(
                "Moneta e2e Dinner at 7pm on March 20 2032", in: testCalendar, edit { $0.startZone = paris; $0.endZone = paris })
            await made.add(dinner.id)
            let stored = try await raw(dinner.id, in: "Europe/Paris")
            #expect(value(stored, "start", "dateTime") == "2032-03-20T19:00:00+01:00")
            #expect(value(stored, "start", "timeZone") == "Europe/Paris")
            #expect(value(stored, "end", "dateTime") == "2032-03-20T20:00:00+01:00")
            #expect(value(stored, "end", "timeZone") == "Europe/Paris")
        }
    }

    @Test func aDeletedEventCannotBeEdited() async throws {
        try await scoped { made in
            let event = try await create(made, "Moneta e2e gone", start: at("2032-06-01 09:00", la))
            try await google.moneta.deleteEvent(event.id, in: testCalendar)
            let error = try await #require(throws: HTTPError.self) { try await change(event.id, edit { $0.title = "x" }) }
            #expect(error.status == 410)
            let stored = try await raw(event.id)
            #expect(value(stored, "status") == "cancelled")
            #expect(value(stored, "summary") == "Moneta e2e gone")
        }
    }
}
