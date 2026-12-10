import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession))
struct FreeBusyTests {
    let google: Google

    init() async throws {
        google = try await Google()
    }

    @Test func theDefaultTimeZoneIsTheOneInGoogleSettings() async throws {
        let theirs = try await google.get("users/me/settings/timezone")["value"] as? String
        #expect(try await google.moneta.timeZone().identifier == theirs)
    }

    @Test func busyIntervalsMatchTheEventGoogleStores() async throws {
        let hour = (Date.now.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let start = Date(timeIntervalSince1970: hour + 3 * 86400)
        let end = start.addingTimeInterval(3600)
        let window = (from: start.addingTimeInterval(-3600), to: end.addingTimeInterval(3600))
        let calendarPath = "calendars/\(google.moneta.segment(testCalendar))/events"
        let body = #"{"summary":"Moneta e2e busy","start":{"dateTime":"\#(start.formatted(.iso8601))"},"end":{"dateTime":"\#(end.formatted(.iso8601))"}}"#
        let created = try await google.call("POST", "\(calendarPath)?sendUpdates=none", body: body)
        let event = try #require(created.object["id"] as? String)
        do {
            let busy = try await google.moneta.freeBusy(of: [testCalendar, "nobody-e2e@example.com"], from: window.from, to: window.to)
            let entry = try #require(busy.calendars[testCalendar])
            #expect(entry.busy.count == 1)
            #expect(entry.busy.first?.start == start)
            #expect(entry.busy.first?.end == end)
            #expect(busy.calendars["nobody-e2e@example.com"]?.errors?.first?.reason == "notFound")

            for name in ["Asia/Kolkata", "Pacific/Kiritimati", "Etc/GMT+12", "America/Los_Angeles", "UTC"] {
                let zone = TimeZone(identifier: name)!
                let body = #"{"timeMin":"\#(window.from.formatted(.iso8601))","timeMax":"\#(window.to.formatted(.iso8601))","timeZone":"\#(name)","items":[{"id":"\#(testCalendar)"}]}"#
                let raw = try await google.call("POST", "freeBusy", body: body).object
                let theirs = ((raw["calendars"] as? [String: Object])?[testCalendar]?["busy"] as? [Object])?.first
                #expect(theirs?["start"] as? String == start.formatted(in: zone))
                #expect(theirs?["end"] as? String == end.formatted(in: zone))
            }

            let stored = try await google.get("\(calendarPath)/\(event)")
            let storedStart = (stored["start"] as? Object)?["dateTime"] as? String
            #expect(storedStart.flatMap { try? Date($0, strategy: .iso8601) } == start)
        } catch {
            _ = try? await google.call("DELETE", "\(calendarPath)/\(event)?sendUpdates=none")
            throw error
        }
        #expect(try await google.call("DELETE", "\(calendarPath)/\(event)?sendUpdates=none").status == 204)
        let after = try await google.moneta.freeBusy(of: [testCalendar], from: window.from, to: window.to)
        #expect(after.calendars[testCalendar]?.busy.isEmpty == true)
    }
}
