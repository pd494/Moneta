import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct CaptureTests {
    let google: Google
    let ny = TimeZone(identifier: "America/New_York")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!

    init() async throws {
        google = try await Google()
    }

    func captured(_ text: String, as kind: Capture.Kind? = nil, in zone: TimeZone) async throws -> Capture {
        try await google.moneta.capture.parse(text, as: kind, in: zone)
    }

    func write(_ capture: Capture, in zone: TimeZone, then check: (Object) async throws -> Void) async throws {
        try #require(capture.guests.isEmpty, "Live tests never add guests")
        let event = try await google.moneta.events.create(in: testCalendar, capture.event(in: zone))
        let path = google.eventPath(event.id)
        do {
            try await check(try await google.event(event.id, zone: zone.identifier))
        } catch {
            _ = try? await google.call("DELETE", path + "?sendUpdates=none")
            throw error
        }
        #expect(try await google.call("DELETE", path + "?sendUpdates=none").status == 204)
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
            let id = segment(try #require(stored["id"] as? String))
            let window = "timeMin=2037-03-09T00:00:00Z&timeMax=2037-03-10T00:00:00Z&timeZone=America/New_York"
            let instances = try await google.items("calendars/\(segment(testCalendar))/events/\(id)/instances?\(window)")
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
        for zone in [TimeZone(identifier: "Pacific/Pago_Pago")!] {
            let capture = try await captured("conference June 1 2037 every year", as: .event, in: zone)
            try await write(capture, in: zone) { stored in
                #expect(value(stored, "start", "date") == "2037-06-01")
                #expect(value(stored, "end", "date") == "2037-06-02")
                #expect(stored["recurrence"] as? [String] == ["RRULE:FREQ=YEARLY"])
            }
        }
    }

    @Test func aTodoSentenceIsStoredWithItsFields() async throws {
        let capture = try await google.moneta.capture.parse("capture e2e todo March 9 2037 for 20m !low", in: ny)
        #expect(capture.kind == .todo)
        let added = try await google.moneta.todos.add(capture.todo)
        do {
            let todo = try await google.moneta.todos.todo(added.id)
            #expect(todo.title == "capture e2e todo")
            #expect(todo.estimateMinutes == 20)
            #expect(todo.priority == .low)
            #expect(todo.due?.text(in: ny) == "2037-03-09")
        } catch {
            try? await google.moneta.todos.delete(added.id)
            throw error
        }
        try await google.moneta.todos.delete(added.id)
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
            guard let name = contact.name, name.contains(" "), SentenceCapture.personNames(in: "coffee with \(name)") == [name] else { continue }
            if SentenceCapture.guest(named: name, among: contacts)?.email == contact.email {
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
