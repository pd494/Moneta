import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct InsightsEndToEndTests {
    let google: Google
    let la = "America/Los_Angeles"

    init() async throws {
        google = try await Google()
    }

    func answer(_ id: String) async throws -> String? {
        let attendees = try await google.event(id)["attendees"] as? [Object] ?? []
        return attendees.first { $0["self"] as? Bool == true }.flatMap { value($0, "responseStatus") }
    }

    func meetingHoursGoogleHolds(from: Date, to: Date) async throws -> Double {
        let query = "?singleEvents=true&maxResults=2500&timeMin=\(google.moneta.segment(from.formatted(.iso8601)))&timeMax=\(google.moneta.segment(to.formatted(.iso8601)))"
        var spans: [(Date, Date)] = []
        for item in try await google.items(google.eventPath() + query) {
            guard let start = value(item, "start", "dateTime"), let end = value(item, "end", "dateTime") else { continue }
            let first = try Date(start, strategy: .iso8601)
            let last = try Date(end, strategy: .iso8601)
            let attendees = item["attendees"] as? [Object] ?? []
            let mine = attendees.first { $0["self"] as? Bool == true }
            let organizerIsMe = (item["organizer"] as? Object)?["self"] as? Bool == true
            let answered = mine.flatMap { value($0, "responseStatus") } ?? (organizerIsMe ? "accepted" : nil)
            let others = attendees.filter { $0["self"] as? Bool != true && $0["resource"] as? Bool != true }
            if item["status"] as? String == "cancelled" || item["transparency"] as? String == "transparent" || answered != "accepted" { continue }
            if others.isEmpty || last.timeIntervalSince(first) >= 8 * 3600 { continue }
            spans.append((max(first, from), min(last, to)))
        }
        var total = 0.0
        var covered = Date.distantPast
        for span in spans.sorted(by: { $0.0 < $1.0 }) where span.1 > span.0 {
            let start = max(span.0, covered)
            if span.1 > start {
                total += span.1.timeIntervalSince(start)
                covered = span.1
            }
        }
        return total / 3600
    }

    @Test func hoursFollowGoogleTimeInsightsRulesForAnswersGuestsOverlapsAndColors() async throws {
        try await google.scoped { made in
            let zone = TimeZone(identifier: la)
            let window = (from: at("2041-03-04", la), to: at("2041-03-11", la))
            let one = try await google.create(
                made, "Moneta e2e insights one", start: at("2041-03-04 09:00", la),
                edit { $0.length = 90; $0.guests = ["sam@example.com"]; $0.meet = false; $0.colorId = "5"; $0.startZone = zone })
            _ = try await google.create(
                made, "Moneta e2e insights group", start: at("2041-03-04 10:00", la),
                edit { $0.length = 120; $0.guests = ["kim@example.com", "lee@example.com"]; $0.meet = false; $0.startZone = zone })
            let declined = try await google.create(
                made, "Moneta e2e insights declined", start: at("2041-03-04 15:00", la),
                edit { $0.length = 60; $0.guests = [testCalendar, "ann@example.com"]; $0.meet = false; $0.startZone = zone })
            let pending = try await google.create(
                made, "Moneta e2e insights pending", start: at("2041-03-04 17:00", la),
                edit { $0.length = 120; $0.guests = [testCalendar, "ann@example.com"]; $0.meet = false; $0.startZone = zone })
            _ = try await google.moneta.respond(to: declined.id, in: testCalendar, .declined)

            #expect(try await answer(declined.id) == "declined")
            #expect(try await answer(pending.id) == "needsAction")
            let stored = try await google.event(one.id)
            #expect((stored["organizer"] as? Object)?["self"] as? Bool == true)
            #expect((stored["attendees"] as? [Object])?.count == 1)

            let result = try await google.moneta.insights(in: [testCalendar], from: window.from, to: window.to, zone: zone!)
            #expect(try await meetingHoursGoogleHolds(from: window.from, to: window.to) == 3)
            #expect(result.meetingHours == 3)
            #expect(result.oneOnOneHours == 1.5)
            #expect(result.groupHours == 1.5)
            #expect(result.needResponseHours == 2)
            #expect(result.focusHours == 0)
            #expect(result.people.map(\.name) == ["kim@example.com", "lee@example.com", "sam@example.com"])
            #expect(result.people.map(\.hours) == [2, 2, 1.5])

            let entry = try await google.get("users/me/calendarList/\(google.moneta.segment(testCalendar))")
            let palette = try await google.get("colors")
            #expect(result.colors.map(\.name) == [value(entry, "backgroundColor"), value(palette, "event", "5", "background")])
            #expect(result.colors.map(\.hours) == [2, 1.5])
        }
    }

    @Test func hoursSkipTheHourADSTChangeRemovesClipToTheWindowAndIgnoreDuplicateCalendars() async throws {
        try await google.scoped { made in
            let zone = TimeZone(identifier: la)
            let window = (from: at("2041-03-10", la), to: at("2041-03-13", la))
            _ = try await google.create(
                made, "Moneta e2e insights spring", start: at("2041-03-09 23:00", la),
                edit { $0.end = at("2041-03-10 05:00", self.la); $0.guests = ["sam@example.com"]; $0.meet = false; $0.startZone = zone; $0.endZone = zone })

            let result = try await google.moneta.insights(in: [testCalendar], from: window.from, to: window.to, zone: zone!)
            #expect(try await meetingHoursGoogleHolds(from: window.from, to: window.to) == 4)
            #expect(result.meetingHours == 4)
            #expect(result.oneOnOneHours == 4)
            #expect(result.groupHours == 0)
            #expect(result.people.map(\.hours) == [4])

            let twice = try await google.moneta.insights(in: [testCalendar, testCalendar], from: window.from, to: window.to, zone: zone!)
            #expect(twice.meetingHours == 4)
            #expect(twice.people.map(\.hours) == [4])
        }
    }
}
