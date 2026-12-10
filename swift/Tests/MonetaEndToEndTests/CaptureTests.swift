import Foundation
import Testing

@testable import Moneta

func inZone<T>(_ zone: TimeZone, _ body: () async throws -> T) async rethrows -> T {
    let previous = NSTimeZone.default
    NSTimeZone.default = zone
    defer { NSTimeZone.default = previous }
    return try await body()
}

@Suite(.enabled(if: hasSession), .serialized)
struct CaptureTests {
    let google: Google
    let ny = TimeZone(identifier: "America/New_York")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    init() async throws {
        google = try await Google()
    }

    func path(_ event: Event) -> String {
        "calendars/\(google.moneta.segment(testCalendar))/events/\(google.moneta.segment(event.id))"
    }

    func captured(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone) async throws -> Capture {
        try await inZone(zone) { try await google.moneta.capture(text, as: kind) }
    }

    func write(_ capture: Capture, in zone: TimeZone, then check: (Object) async throws -> Void) async throws {
        let edit = await inZone(zone) { capture.event }
        let event = try await google.moneta.createEvent(in: testCalendar, edit)
        do {
            try await check(try await google.get(path(event) + "?timeZone=\(zone.identifier)"))
        } catch {
            _ = try? await google.call("DELETE", path(event) + "?sendUpdates=none")
            throw error
        }
        #expect(try await google.call("DELETE", path(event) + "?sendUpdates=none").status == 204)
    }

    @Test func aSentenceBecomesATimedRepeatingEventInTheChosenZone() async throws {
        let capture = try await captured("planning with Zxqvortha on March 2 2037 at 2pm for 30m every week @nowhere !high", in: ny)
        #expect(capture.kind == .event)
        #expect(capture.guests.isEmpty)
        try await write(capture, in: ny) { stored in
            #expect(value(stored, "summary") == "planning with Zxqvortha @nowhere")
            #expect(value(stored, "start", "dateTime") == "2037-03-02T14:00:00-05:00")
            #expect(value(stored, "start", "timeZone") == "America/New_York")
            #expect(value(stored, "end", "dateTime") == "2037-03-02T14:30:00-05:00")
            #expect(stored["recurrence"] as? [String] == ["RRULE:FREQ=WEEKLY"])
            #expect(stored["attendees"] == nil)
            let id = google.moneta.segment(try #require(stored["id"] as? String))
            let window = "timeMin=2037-03-09T00:00:00Z&timeMax=2037-03-10T00:00:00Z&timeZone=America/New_York"
            let instances = try await google.items("calendars/\(google.moneta.segment(testCalendar))/events/\(id)/instances?\(window)")
            #expect(instances.count == 1)
            #expect(value(instances[0], "start", "dateTime") == "2037-03-09T14:00:00-04:00")
        }
    }

    @Test func aRangeAcrossDaysKeepsItsEnd() async throws {
        let capture = try await captured("flight March 9 2037 9am to March 10 2037 5pm", in: ny)
        try await write(capture, in: ny) { stored in
            #expect(value(stored, "summary") == "flight")
            #expect(value(stored, "start", "dateTime") == "2037-03-09T09:00:00-04:00")
            #expect(value(stored, "end", "dateTime") == "2037-03-10T17:00:00-04:00")
        }
    }

    @Test func anAllDayRangeKeepsEveryDay() async throws {
        for (text, start, end) in [("trip from dec 20 2037 to dec 22 2037", "2037-12-20", "2037-12-23"), ("trip from march 8 2037 to march 10 2037", "2037-03-08", "2037-03-11")] {
            let capture = try await captured(text, as: .event, in: ny)
            try await write(capture, in: ny) { stored in
                #expect(value(stored, "summary") == "trip")
                #expect(value(stored, "start", "date") == start)
                #expect(value(stored, "end", "date") == end)
            }
        }
    }

    @Test func aTimeWithoutALengthUsesTheCalendarDefaultLength() async throws {
        let capture = try await captured("dentist March 9 2037 at 3pm", in: tokyo)
        let setting = try await google.get("users/me/settings/defaultEventLength")
        let text = try #require(setting["value"] as? String)
        let minutes = try #require(Double(text))
        try await write(capture, in: tokyo) { stored in
            let start = try Date(try #require(value(stored, "start", "dateTime")), strategy: .iso8601)
            let end = try Date(try #require(value(stored, "end", "dateTime")), strategy: .iso8601)
            #expect(value(stored, "start", "dateTime") == "2037-03-09T15:00:00+09:00")
            #expect(value(stored, "start", "timeZone") == "Asia/Tokyo")
            #expect(end.timeIntervalSince(start) == minutes * 60)
        }
    }

    @Test func aForcedEventWithoutATimeIsAllDayAndFollowsTheZone() async throws {
        for zone in [tokyo, TimeZone(identifier: "Pacific/Pago_Pago")!] {
            let capture = try await captured("conference June 1 2037 every year", as: .event, in: zone)
            try await write(capture, in: zone) { stored in
                #expect(value(stored, "start", "date") == "2037-06-01")
                #expect(value(stored, "end", "date") == "2037-06-02")
                #expect(stored["recurrence"] as? [String] == ["RRULE:FREQ=YEARLY"])
            }
        }
    }

    @Test func aGuestIsWrittenToTheEvent() async throws {
        var capture = try await captured("launch review March 10 2037 at 9am for 1h", in: tokyo)
        capture.guests = [Contact(person: "people/capture", name: "Capture Guest", email: "capture-guest@example.com", photo: nil)]
        try await write(capture, in: tokyo) { stored in
            var emails: [String] = []
            for attendee in stored["attendees"] as? [Object] ?? [] where attendee["organizer"] as? Bool != true {
                emails.append(attendee["email"] as? String ?? "")
            }
            #expect(emails == ["capture-guest@example.com"])
            #expect(value(stored, "end", "dateTime") == "2037-03-10T10:00:00+09:00")
        }
    }

    @Test func aTodoSentenceIsStoredWithItsFields() async throws {
        try await inZone(ny) {
            let capture = try await google.moneta.capture("capture e2e todo March 9 2037 for 20m !low")
            #expect(capture.kind == .todo)
            let added = try await google.moneta.addTodo(capture.todo)
            do {
                let todo = try await google.moneta.todo(added.id)
                #expect(todo.title == "capture e2e todo")
                #expect(todo.estimateMinutes == 20)
                #expect(todo.priority == .low)
                #expect(todo.due?.text == "2037-03-09")
            } catch {
                try? await google.moneta.deleteTodo(added.id)
                throw error
            }
            try await google.moneta.deleteTodo(added.id)
        }
    }

    @Test func aNameThatMatchesOneContactIsTheGuestTheCliWouldAdd() async throws {
        let people = try await google.get("people/me/connections?personFields=names,emailAddresses&pageSize=1000", base: "https://people.googleapis.com/v1/")
        var contacts: [Contact] = []
        for person in people["connections"] as? [Object] ?? [] {
            let name = (person["names"] as? [Object])?.first?["displayName"] as? String
            for email in person["emailAddresses"] as? [Object] ?? [] {
                contacts.append(Contact(person: person["resourceName"] as? String ?? "", name: name, email: email["value"] as? String ?? "", photo: nil))
            }
        }
        var chosen: Contact?
        for contact in contacts {
            guard let name = contact.name, name.contains(" "), personNames(in: "coffee with \(name)") == [name] else { continue }
            if guest(named: name, among: contacts)?.email == contact.email {
                chosen = contact
                break
            }
        }
        let pick = try #require(chosen)
        let name = try #require(pick.name)
        let capture = try await captured("coffee with \(name) on March 9 2037 at 2pm", in: ny)
        let added = capture.guests.map { $0.email.lowercased() } == [pick.email.lowercased()]
        #expect(added)
        #expect(capture.unmatched.isEmpty)
    }
}
