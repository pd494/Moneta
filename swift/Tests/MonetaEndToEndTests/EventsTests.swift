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
    let holidays = "en.usa#holiday@group.v.calendar.google.com"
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
        try await google.moneta.editEvent(id, in: testCalendar, edit)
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

            let before = try await google.stable(flight.id)
            _ = try await change(flight.id, edit { $0.end = at("2027-06-11 17:00", "Europe/London") })
            let longer = try await google.event(flight.id)
            #expect(value(longer, "start", "timeZone") == la)
            #expect(value(longer, "end", "timeZone") == "Europe/London")
            #expect(value(longer, "start", "dateTime") == value(try await google.event(flight.id), "start", "dateTime"))
            _ = try await change(flight.id, edit { $0.end = at("2027-06-11 16:00", "Europe/London") })
            #expect(try await changes(flight.id, since: before) == [])
        }
    }

    @Test func anAllDayEventKeepsItsDateInAnyZone() async throws {
        try await google.scoped { made in
            let tokyo = TimeZone(identifier: "Asia/Tokyo")
            let day = try await google.create(
                made, "Moneta e2e all-day", start: at("2027-07-04", "Asia/Tokyo"), edit { $0.allDay = true; $0.startZone = tokyo })
            let stored = try await google.event(day.id)
            #expect(value(stored, "start", "date") == "2027-07-04")
            #expect(value(stored, "end", "date") == "2027-07-05")
            #expect(value(stored, "start", "dateTime") == nil)
            let shown = try await google.moneta.event(day.id, in: testCalendar)
            #expect(shown.start.isDay)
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

    @Test func anEventEndingAtMidnightStaysOneDayWhenItBecomesAllDay() async throws {
        try await google.scoped { made in
            let evening = try await google.create(
                made, "Moneta e2e midnight", start: at("2027-05-01 20:00", la), edit { $0.end = at("2027-05-02 00:00", self.la) })
            #expect(value(try await google.event(evening.id), "end", "dateTime") == "2027-05-02T00:00:00-07:00")
            let before = try await google.stable(evening.id)
            _ = try await change(evening.id, edit { $0.allDay = true })
            let allDay = try await google.event(evening.id)
            #expect(value(allDay, "start", "date") == "2027-05-01")
            #expect(value(allDay, "end", "date") == "2027-05-02")
            #expect(value(allDay, "start", "dateTime") == nil)
            _ = try await change(
                evening.id, edit { $0.allDay = false; $0.start = at("2027-05-01 20:00", self.la); $0.end = at("2027-05-02 00:00", self.la) })
            #expect(try await changes(evening.id, since: before) == [])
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

            let shorter = try await change(event.id, edit { $0.allDay = true })
            #expect(shorter.start.isDay)
            let timed = try await change(event.id, edit { $0.allDay = false; $0.start = at("2027-08-02 09:00", self.la); $0.length = 30 })
            #expect(value(try await google.event(timed.id), "end", "dateTime") == "2027-08-02T09:30:00-07:00")
        }
    }

    @Test func draggingAnEdgeChangesOnlyTheStartOrOnlyTheEnd() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e edge", start: at("2027-08-03 09:00", la))
            let before = try await google.stable(event.id)
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 08:15", self.la); $0.keepEnd = true })
            var stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-03T08:15:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-03T10:00:00-07:00")
            _ = try await change(event.id, edit { $0.start = at("2027-08-03 09:00", self.la); $0.keepEnd = true })
            #expect(try await changes(event.id, since: before) == [])

            _ = try await change(event.id, edit { $0.end = at("2027-08-03 10:45", self.la) })
            stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-03T09:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-03T10:45:00-07:00")
            _ = try await change(event.id, edit { $0.end = at("2027-08-03 10:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func draggingTheEndAcrossMidnightMakesAMultiDayEvent() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e overnight", start: at("2027-08-04 22:00", la))
            _ = try await change(event.id, edit { $0.end = at("2027-08-05 02:00", self.la) })
            let stored = try await google.event(event.id)
            #expect(value(stored, "start", "dateTime") == "2027-08-04T22:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2027-08-05T02:00:00-07:00")
            _ = try await change(event.id, edit { $0.allDay = true })
            let allDay = try await google.event(event.id)
            #expect(value(allDay, "start", "date") == "2027-08-04")
            #expect(value(allDay, "end", "date") == "2027-08-06")
        }
    }

    @Test func movingToAnotherDayKeepsTheLengthAndMovingBackRestoresIt() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e move", start: at("2027-09-01 10:00", la), edit { $0.length = 90 })
            let before = try await google.stable(event.id)
            _ = try await change(event.id, edit { $0.start = at("2027-09-03 15:30", self.la) })
            let moved = try await google.event(event.id)
            #expect(value(moved, "start", "dateTime") == "2027-09-03T15:30:00-07:00")
            #expect(value(moved, "end", "dateTime") == "2027-09-03T17:00:00-07:00")
            _ = try await change(event.id, edit { $0.start = at("2027-09-01 10:00", self.la) })
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func unicodeAndALongDescriptionSurvive() async throws {
        try await google.scoped { made in
            let title = "Moneta e2e 日本語 🎉 Ünïcödé עברית"
            let long = String(repeating: "word 語 ", count: 1200).prefix(8000)
            let event = try await google.create(made, title, start: at("2027-10-01 09:00", la), edit { $0.description = String(long) })
            let stored = try await google.event(event.id)
            #expect(value(stored, "summary") == title)
            #expect(value(stored, "description") == String(long))
            #expect(value(stored, "description")?.count == 8000)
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

    @Test func wrongIDsAndOtherCalendarsAnswerNotFound() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e ids", start: at("2027-10-03 09:00", la))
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
            let hidden = try await google.call("GET", google.eventPath(event.id, in: "primary"))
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
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e delete", start: at("2027-10-05 09:00", la))
            try await google.moneta.deleteEvent(event.id, in: testCalendar)
            #expect(value(try await google.event(event.id), "status") == "cancelled")
            let window = try await google.moneta.events(in: [testCalendar], from: at("2027-10-05", la), to: at("2027-10-06", la))
            #expect(!window.contains { $0.id == event.id })
        }
    }

    @Test func quickAddReadsASentence() async throws {
        try await google.scoped { made in
            let lunch = try await google.moneta.quickAdd("Moneta e2e Lunch with Sam tomorrow 1pm", in: testCalendar, EventEdit())
            await made.add(lunch.id)
            let stored = try await google.event(lunch.id)
            #expect(value(stored, "summary") == "Moneta e2e Lunch with Sam")
            let tomorrow = Calendar.gregorian(TimeZone(identifier: la)!).adding(days: 1, to: .now)
            let expected = tomorrow.formatted(Date.ISO8601FormatStyle(timeZone: TimeZone(identifier: la)!).year().month().day())
            #expect(value(stored, "start", "dateTime")?.hasPrefix(expected + "T13:00:00") == true)

            let trip = try await google.moneta.quickAdd(
                "Moneta e2e Trip Friday to Sunday", in: testCalendar, edit { $0.location = "Lisbon" })
            await made.add(trip.id)
            let storedTrip = try await google.event(trip.id)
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
        try await google.scoped { made in
            let token = "zebrafish\(Int.random(in: 100_000...999_999))"
            let event = try await google.create(made, "Moneta e2e \(token)", start: at("2027-10-06 09:00", la))
            let found = try await google.moneta.events(in: [testCalendar], matching: token)
            #expect(found.map(\.id) == [event.id])
            let listed = try await google.get(google.eventPath() + "?q=\(token)")
            #expect((listed["items"] as? [Object])?.compactMap { $0["id"] as? String } == [event.id])
            #expect(try await google.moneta.events(in: [testCalendar], matching: "nosuchword\(token)").isEmpty)
        }
    }

    @Test func listingAWindowMatchesGoogle() async throws {
        try await google.scoped { made in
            let day = try await google.create(made, "Moneta e2e window day", start: at("2027-10-07", la), edit { $0.allDay = true })
            let timed = try await google.create(made, "Moneta e2e window timed", start: at("2027-10-07 15:00", la))
            let window = (from: at("2027-10-07", la), to: at("2027-10-08", la))
            let ours = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to)
            #expect(ours.map(\.id) == [day.id, timed.id])
            let query = "?singleEvents=true&timeMin=\(google.moneta.segment(window.from.formatted(.iso8601)))&timeMax=\(google.moneta.segment(window.to.formatted(.iso8601)))"
            let theirs = try await google.get(google.eventPath() + query)
            #expect((theirs["items"] as? [Object])?.compactMap { $0["id"] as? String }.sorted() == [day.id, timed.id].sorted())
            let selected = try await google.moneta.events(in: [], from: window.from, to: window.to)
            #expect(selected.contains { $0.id == timed.id && $0.calendar == testCalendar })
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
            let stored = try await google.event(first[0].id)
            #expect(value(stored, "start", "timeZone") == ny)
            #expect(value(try await google.event(first[0].id, zone: ny), "start", "dateTime") == "2027-11-01T09:00:00-04:00")
            #expect(value(stored, "iCalUID") == uid)
            let day = try await google.event(first[1].id)
            #expect(value(day, "start", "date") == "2027-11-02")
            #expect(value(day, "end", "date") == "2027-11-04")
            #expect((day["recurrence"] as? [String]) == ["RRULE:FREQ=DAILY;COUNT=2"])

            let second = try await google.moneta.importEvents(calendar("Moneta e2e imported again"), into: testCalendar)
            #expect(second.map(\.id) == first.map(\.id))
            let listing = try await google.get(google.eventPath() + "?iCalUID=\(google.moneta.segment(uid))")
            #expect((listing["items"] as? [Object])?.count == 1)
            #expect(value(try await google.event(first[0].id), "summary") == "Moneta e2e imported again")
        }
    }

    @Test func exportWritesWhatGoogleStores() async throws {
        try await google.scoped { made in
            let event = try await google.create(
                made, "Moneta e2e export, ; \n line", start: at("2027-11-02 09:00", ny),
                edit { $0.startZone = TimeZone(identifier: self.ny); $0.location = "Café 🎉" })
            _ = try await google.create(made, "Moneta e2e export day", start: at("2027-11-03", la), edit { $0.allDay = true })
            let window = (from: at("2027-11-02", ny), to: at("2027-11-04", ny))
            let text = formatICalendar(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to))
            #expect(text.contains("UID:" + (value(try await google.event(event.id), "iCalUID") ?? "")))
            #expect(text.contains("DTSTART;TZID=America/New_York:20271102T090000\r\n"))
            #expect(text.contains("DTEND;TZID=America/New_York:20271102T100000\r\n"))
            #expect(text.contains("SUMMARY:Moneta e2e export\\, \\; \\n line\r\n"))
            #expect(text.contains("DTSTART;VALUE=DATE:20271103\r\n"))
            #expect(text.contains("DTEND;VALUE=DATE:20271104\r\n"))
        }
    }

    @Test func oneInstanceOfARepeatingEventCanBeEditedAndDeleted() async throws {
        try await google.scoped { made in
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

            let before = try await google.stable(series.id)
            _ = try await change(instance.id, edit { $0.title = "Moneta e2e one only"; $0.start = at("2027-12-02 11:00", self.la) })
            let storedInstance = try await google.event(instance.id)
            #expect(value(storedInstance, "summary") == "Moneta e2e one only")
            #expect(value(storedInstance, "recurringEventId") == series.id)
            #expect(value(storedInstance, "start", "dateTime") == "2027-12-02T11:00:00-08:00")
            #expect(try await changes(series.id, since: before) == [])

            try await google.moneta.deleteEvent(window[2].id, in: testCalendar)
            #expect(value(try await google.event(window[2].id), "status") == "cancelled")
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
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e moving", start: at("2027-10-08 09:00", la))
            let moved = try await change(event.id, edit { $0.calendar = other })
            #expect(moved.calendar == other)
            #expect(try await google.call("GET", google.eventPath(event.id, in: other)).status == 200)
            #expect(value(try await google.event(event.id), "status") == "cancelled")
            _ = try await google.call("DELETE", google.eventPath(event.id, in: other) + "?sendUpdates=none")
        }
    }

    func starts(of uid: String) async throws -> [String] {
        var starts: [String] = []
        for item in try await google.items(google.eventPath() + "?singleEvents=true&orderBy=startTime&iCalUID=\(google.moneta.segment(uid))") {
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
        try await google.scoped { made in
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
            for item in try await google.items(google.eventPath() + "?showDeleted=true&iCalUID=\(google.moneta.segment(uid))")
            where value(item, "status") == "cancelled" {
                cancelled.append(item)
            }
            #expect(cancelled.count == 1)
            #expect(value(cancelled[0], "recurringEventId") == series.id)
            #expect(value(cancelled[0], "originalStartTime", "dateTime") == "2032-04-06T09:00:00-07:00")
        }
    }

    @Test func aBadFileWritesNothingAndARateLimitedImportCanRunAgain() async throws {
        try await google.scoped { made in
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
            #expect(try await google.items(google.eventPath() + "?showDeleted=true&iCalUID=\(google.moneta.segment("one-" + uid))").isEmpty)

            let broken = event("two", "DTSTART;TZID=America/Los_Angeles:20320502T090000", "RRULE:FREQ=BOGUS\n")
            let stopped = try await #require(throws: HTTPError.self) {
                try await google.moneta.importEvents(good + broken, into: testCalendar)
            }
            #expect(stopped.message.contains("Imported 1 of 2 events. Run the same import again."))
            let first = try await google.items(google.eventPath() + "?iCalUID=\(google.moneta.segment("one-" + uid))")
            #expect(first.count == 1)
            await made.add(try #require(value(first[0], "id")))

            let fixed = event("two", "DTSTART;TZID=America/Los_Angeles:20320502T090000")
            let again = try await google.moneta.importEvents(good + fixed, into: testCalendar)
            for event in again { await made.add(event.id) }
            #expect(again[0].id == value(first[0], "id"))
            #expect(try await google.items(google.eventPath() + "?iCalUID=\(google.moneta.segment("one-" + uid))").count == 1)
            #expect(try await google.items(google.eventPath() + "?iCalUID=\(google.moneta.segment("two-" + uid))").count == 1)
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

            let ordinary = try await google.create(made, "Moneta e2e fall back day", start: at("2032-11-07 03:30", la))
            let after = try await google.event(ordinary.id)
            #expect(value(after, "start", "dateTime") == "2032-11-07T03:30:00-08:00")
            #expect(value(after, "end", "dateTime") == "2032-11-07T04:30:00-08:00")
            #expect(value(after, "end", "timeZone") == la)
        }
    }

    @Test func quickAddWithAZoneReadsTheTypedTimeInThatZone() async throws {
        try await google.scoped { made in
            let paris = TimeZone(identifier: "Europe/Paris")
            let dinner = try await google.moneta.quickAdd(
                "Moneta e2e Dinner at 7pm on March 20 2032", in: testCalendar, edit { $0.startZone = paris; $0.endZone = paris })
            await made.add(dinner.id)
            let stored = try await google.event(dinner.id, zone: "Europe/Paris")
            #expect(value(stored, "start", "dateTime") == "2032-03-20T19:00:00+01:00")
            #expect(value(stored, "start", "timeZone") == "Europe/Paris")
            #expect(value(stored, "end", "dateTime") == "2032-03-20T20:00:00+01:00")
            #expect(value(stored, "end", "timeZone") == "Europe/Paris")
        }
    }

    @Test func aDeletedEventCannotBeEdited() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e gone", start: at("2032-06-01 09:00", la))
            try await google.moneta.deleteEvent(event.id, in: testCalendar)
            let error = try await #require(throws: HTTPError.self) { try await change(event.id, edit { $0.title = "x" }) }
            #expect(error.status == 410)
            let stored = try await google.event(event.id)
            #expect(value(stored, "status") == "cancelled")
            #expect(value(stored, "summary") == "Moneta e2e gone")
        }
    }

    func weekly(_ made: Made, _ title: String, start: String) async throws -> [String] {
        let event = try await google.create(
            made, title, start: at(start, la),
            edit {
                $0.startZone = TimeZone(identifier: self.la)
                $0.recurrence = ["RRULE:FREQ=WEEKLY;COUNT=3"]
                $0.guests = [testCalendar, "alice@example.com"]
                $0.meet = false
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
            try await google.moneta.deleteEvent(event.id, in: testCalendar)
            let trash = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.contains { $0.id == event.id && $0.status == "cancelled" })
            #expect(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to).isEmpty)

            let restored = try await google.moneta.restoreEvent(event.id, in: testCalendar)
            #expect(restored.status == "confirmed")
            let stored = try await google.event(event.id)
            #expect(value(stored, "status") == "confirmed")
            #expect(value(stored, "summary") == "Moneta e2e restore")
            #expect(value(stored, "start", "dateTime") == "2032-03-02T09:00:00-08:00")
            #expect(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to).map(\.id) == [event.id])
        }
    }

    @Test func aDeletedInstanceIsRestoredAndItsSeriesIsWholeAgain() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e restore series", start: "2032-03-09 09:00")
            let window = (from: at("2032-03-09", la), to: at("2032-03-30", la))
            try await google.moneta.deleteEvent(ids[2], in: testCalendar)
            #expect(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to).map(\.id) == [ids[1], ids[3]])
            let trash = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.filter { $0.recurringEventId == ids[0] && $0.status == "cancelled" }.map(\.id) == [ids[2]])

            _ = try await google.moneta.restoreEvent(ids[2], in: testCalendar)
            #expect(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to).map(\.id) == Array(ids[1...3]))
        }
    }

    @Test func restoringAnInstanceOfADeletedSeriesBringsBackTheWholeSeries() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e restore deleted series", start: "2032-07-06 09:00")
            let window = (from: at("2032-07-06", la), to: at("2032-07-27", la))
            try await google.moneta.deleteEvent(ids[0], in: testCalendar)
            func live() async throws -> [String] {
                try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to).filter { $0.recurringEventId == ids[0] }.map(\.id)
            }
            #expect(try await live().isEmpty)
            let trash = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to, deleted: true)
            #expect(trash.filter { $0.recurringEventId == ids[0] && $0.status == "cancelled" }.map(\.id) == Array(ids[1...3]))

            let restored = try await google.moneta.restoreEvent(ids[2], in: testCalendar)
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
            _ = try await google.moneta.respond(to: original.id, in: testCalendar, .accepted, comment: "see you")
            let source = try await google.event(original.id)
            #expect(source["hangoutLink"] != nil)
            #expect(try await answer(original.id) == "accepted")

            let copy = try await google.moneta.duplicateEvent(original.id, in: testCalendar)
            await made.add(copy.id)
            let stored = try await google.event(copy.id)
            #expect(copy.id != original.id)
            #expect(value(stored, "iCalUID") != value(source, "iCalUID"))
            for key in ["summary", "location", "description", "colorId"] { #expect(value(stored, key) == value(source, key)) }
            #expect(value(stored, "start", "dateTime") == "2032-04-06T14:00:00-07:00")
            #expect(value(stored, "end", "dateTime") == "2032-04-06T15:00:00-07:00")
            #expect(try await emails(copy.id) == [testCalendar, "alice@example.com"].sorted())
            #expect(try await answer(copy.id) == "needsAction")
            #expect(try await attendee(copy.id, testCalendar)?["comment"] == nil)
            let link = try #require(stored["hangoutLink"] as? String)
            #expect(link.hasPrefix("https://meet.google.com/") && link != value(source, "hangoutLink"))
            #expect(value(try await google.event(original.id), "hangoutLink") == value(source, "hangoutLink"))
            #expect(try await answer(original.id) == "accepted")

            try await google.moneta.deleteEvent(copy.id, in: testCalendar)
            await rejects(410) { try await google.moneta.duplicateEvent(copy.id, in: testCalendar) }
            await rejects(404) { try await google.moneta.duplicateEvent("nonexistent", in: testCalendar) }
        }
    }

    @Test func duplicatingOneInstanceMakesASingleEventAtThatTime() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e duplicate instance", start: "2032-04-13 09:00")
            let copy = try await google.moneta.duplicateEvent(ids[2], in: testCalendar)
            await made.add(copy.id)
            let stored = try await google.event(copy.id)
            #expect(value(stored, "start", "dateTime") == "2032-04-20T09:00:00-07:00")
            #expect(stored["recurringEventId"] == nil && stored["recurrence"] == nil)
            let again = try await google.moneta.duplicateEvent(ids[2], in: testCalendar, to: testCalendar)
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
            _ = try await google.moneta.respond(to: declined.id, in: testCalendar, .declined)
            let window = (from: at("2032-05-04", la), to: at("2032-05-05", la))
            let listed = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to, showDeclined: false)
            #expect(listed.map(\.id) == [kept.id])
            let shown = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to)
            #expect(shown.map(\.id) == [declined.id, kept.id])
            let searched = try await google.moneta.events(
                in: [testCalendar], from: window.from, to: window.to, matching: "Moneta e2e declined", showDeclined: false)
            #expect(searched.map(\.id) == [kept.id])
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
            _ = try await change(declined.id, edit { $0.optionalGuests = ["alice@example.com"] })
            #expect(try await !linked(declined.id))
            #expect(try await attendee(declined.id, "alice@example.com")?["optional"] as? Bool == true)

            let plain = try await google.create(made, "Moneta e2e later guest", start: at("2032-05-11 13:00", la))
            #expect(try await !linked(plain.id))
            _ = try await change(plain.id, edit { $0.guests = ["alice@example.com"] })
            #expect(try await linked(plain.id) == automatic)
            let link = try await google.event(plain.id)["hangoutLink"] as? String
            _ = try await change(plain.id, edit { $0.guests = ["bob@example.com"] })
            #expect(try await google.event(plain.id)["hangoutLink"] as? String == link)

            let silent = try await google.create(made, "Moneta e2e title only", start: at("2032-05-11 15:00", la))
            _ = try await change(silent.id, edit { $0.title = "Moneta e2e title only again" })
            #expect(try await !linked(silent.id))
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

            let event = try await google.moneta.event(id, in: testCalendar)
            #expect(event.hangoutLink == nil && event.videoLink == "https://zoom.us/j/123")
            #expect(try await google.moneta.meetLink(of: id, in: testCalendar) == "https://zoom.us/j/123")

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
            _ = try await google.moneta.respond(to: ids[1], in: testCalendar, .accepted, comment: "mine")
            _ = try await google.moneta.respond(to: ids[3], in: testCalendar, .tentative)

            let shown = try await google.moneta.respond(to: ids[2], in: testCalendar, scope: .following, .declined)
            #expect(shown.id == ids[2])
            #expect(try await answer(ids[1]) == "accepted")
            #expect(try await attendee(ids[1], testCalendar)?["comment"] as? String == "mine")
            #expect(try await answer(ids[2]) == "declined")
            #expect(try await answer(ids[3]) == "declined")
            _ = try await google.moneta.respond(to: ids[1], in: testCalendar, .needsAction)
            #expect(try await answer(ids[1]) == start)

            _ = try await google.moneta.respond(to: ids[2], in: testCalendar, scope: .this, .accepted, comment: "only this")
            #expect(try await answer(ids[2]) == "accepted")
            #expect(try await answer(ids[3]) == "declined")
            #expect(try await answer(ids[1]) == start)
            #expect(try await attendee(ids[2], testCalendar)?["comment"] as? String == "only this")

            let master = try await google.moneta.respond(to: ids[3], in: testCalendar, scope: .all, .tentative)
            #expect(master.id == ids[0])
            for id in ids { #expect(try await answer(id) == "tentative") }
        }
    }

    @Test func answeringFollowingKeepsAnEarlierInstancesOwnComment() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e respond comment", start: "2032-09-07 09:00")
            _ = try await google.moneta.respond(to: ids[1], in: testCalendar, .accepted, comment: "earlier own")
            _ = try await google.moneta.respond(to: ids[2], in: testCalendar, scope: .following, .accepted)
            #expect(try await attendee(ids[1], testCalendar)?["comment"] as? String == "earlier own")
            #expect(try await answer(ids[1]) == "accepted")
            #expect(try await answer(ids[2]) == "accepted")
            #expect(try await answer(ids[3]) == "accepted")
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
            _ = try await google.moneta.respond(to: first[1], in: testCalendar, scope: .following, .declined)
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
            let tail = try await #require(throws: HTTPError.self) {
                try await google.moneta.editEvent(ids[2], in: testCalendar, scope: .following, edit { $0.calendar = "somewhere@group.calendar.google.com" })
            }
            #expect(tail.status == 400 && tail.message.contains("--scope all"))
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
            let imported = try await google.moneta.importEvents(text, into: testCalendar)
            await made.add(imported[0].id)
            let stored = try await google.event(imported[0].id)
            #expect(value(stored, "organizer", "email") == testCalendar)
            #expect(try await emails(imported[0].id) == [testCalendar, "pat@example.com", "sam@example.com"].sorted())
            #expect(try await attendee(imported[0].id, "sam@example.com")?["optional"] as? Bool == true)
            #expect(try await attendee(imported[0].id, "sam@example.com")?["responseStatus"] as? String == "declined")
            #expect(try await attendee(imported[0].id, "sam@example.com")?["displayName"] as? String == "Sam")
            #expect(try await attendee(imported[0].id, "pat@example.com")?["responseStatus"] as? String == "needsAction")
            let reminders = try #require(stored["reminders"] as? Object)
            #expect(reminders["useDefault"] as? Bool == false)
            let overrides = try #require(reminders["overrides"] as? [Object]).map { "\($0["method"] ?? ""):\($0["minutes"] ?? "")" }
            #expect(overrides.sorted() == ["email:90", "popup:1440"])

            let window = (from: at("2032-06-22", la), to: at("2032-06-23", la))
            let exported = formatICalendar(try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to))
                .replacingOccurrences(of: "\r\n ", with: "")
            #expect(exported.contains("ORGANIZER;CN=\"Moneta test\":mailto:\(testCalendar)\r\n"))
            #expect(exported.contains("ATTENDEE;ROLE=OPT-PARTICIPANT;PARTSTAT=DECLINED;CN=\"Sam\":mailto:sam@example.com\r\n"))
            #expect(exported.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=NEEDS-ACTION:mailto:pat@example.com\r\n"))
            #expect(exported.contains("ATTENDEE;ROLE=REQ-PARTICIPANT;PARTSTAT=ACCEPTED;CN=\"Moneta test\":mailto:\(testCalendar)\r\n"))
        }
    }

    @Test func importIgnoresAnOrganizerOutsideTheCalendar() async throws {
        try await google.scoped { made in
            let text = """
                BEGIN:VCALENDAR\r
                VERSION:2.0\r
                BEGIN:VEVENT\r
                UID:moneta-e2e-\(UUID().uuidString)@example.com\r
                DTSTART;TZID=America/Los_Angeles:20320623T090000\r
                DTEND;TZID=America/Los_Angeles:20320623T100000\r
                SUMMARY:Moneta e2e outside organizer\r
                ORGANIZER;CN=Meetup:mailto:info@example.com\r
                END:VEVENT\r
                END:VCALENDAR\r

                """
            let imported = try await google.moneta.importEvents(text, into: testCalendar)
            await made.add(imported[0].id)
            #expect(imported.count == 1)
            #expect(value(try await google.event(imported[0].id), "organizer", "email") == testCalendar)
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

    @Test func searchFiltersKeepWhatGoogleHoldsForGuestsPlacesAndText() async throws {
        try await google.scoped { made in
            let token = "zebrafish\(Int.random(in: 100_000...999_999))"
            let plan = try await google.create(
                made, "Moneta e2e \(token) plan", start: at("2041-05-06 09:00", la),
                edit { $0.guests = ["Alice.Filter@example.com"]; $0.meet = false; $0.location = "Room Ünï 9" })
            let retro = try await google.create(
                made, "Moneta e2e \(token) retro", start: at("2041-05-06 11:00", la),
                edit { $0.guests = ["bob.filter@example.com"]; $0.meet = false; $0.location = "Hall"; $0.description = "SecretWord inside" })
            let other = try await google.create(made, "Moneta e2e \(token) solo", start: at("2041-05-06 13:00", la))
            let window = (from: at("2041-05-06", la), to: at("2041-05-07", la))

            func found(matching text: String? = token, _ filter: EventFilter) async throws -> [String] {
                let events = try await google.moneta.events(in: [testCalendar], from: window.from, to: window.to, matching: text)
                return events.filter(filter.matches).map(\.id)
            }

            #expect(try await found(EventFilter()) == [plan.id, retro.id, other.id])
            #expect(try await found(EventFilter(who: "", place: "", without: "")) == [plan.id, retro.id, other.id])
            let twice = try await google.moneta.events(in: [testCalendar, testCalendar], from: window.from, to: window.to, matching: token)
            #expect(twice.map(\.id) == [plan.id, retro.id, other.id])
            #expect(try await found(EventFilter(who: "ALICE.filter")) == [plan.id])
            #expect(try await found(EventFilter(who: "bob")) == [retro.id])
            #expect(try await found(EventFilter(who: "example.com")) == [plan.id, retro.id])
            #expect(try await found(EventFilter(place: "room ÜNÏ")) == [plan.id])
            #expect(try await found(EventFilter(who: "example.com", place: "hall")) == [retro.id])
            #expect(try await found(EventFilter(without: "secretword")) == [plan.id, other.id])
            #expect(try await found(EventFilter(without: "RETRO")) == [plan.id, other.id])
            #expect(try await found(EventFilter(place: "room", without: "hall")) == [plan.id])
            #expect(try await found(matching: nil, EventFilter(who: "filter")) == [plan.id, retro.id])
            #expect(try await found(matching: nil, EventFilter(without: token)).isEmpty)

            let theirs = try await google.get(google.eventPath() + "?singleEvents=true&q=alice.filter@example.com")
            #expect((theirs["items"] as? [Object])?.compactMap { $0["id"] as? String } == [plan.id])
            let stored = try await google.event(retro.id)
            #expect(value(stored, "description") == "SecretWord inside")
            #expect(value(stored, "location") == "Hall")
        }
    }
}
