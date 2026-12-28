import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct FindTimeTests {
    let google: Google
    let unreadable = "nobody-e2e@example.com"

    init() async throws {
        google = try await Google()
    }

    func withEvents(_ bodies: [String], _ check: () async throws -> Void) async throws {
        let path = "calendars/\(segment(testCalendar))/events"
        var ids: [String] = []
        do {
            for body in bodies {
                let created = try await google.call("POST", "\(path)?sendUpdates=none", body: body)
                ids.append(try #require(created.object["id"] as? String))
            }
            try await check()
        } catch {
            for id in ids { _ = try? await google.call("DELETE", "\(path)/\(id)?sendUpdates=none") }
            throw error
        }
        for id in ids { #expect(try await google.call("DELETE", "\(path)/\(id)?sendUpdates=none").status == 204) }
    }

    func timed(_ start: Date, _ end: Date) -> String {
        #"{"summary":"Moneta e2e find time","start":{"dateTime":"\#(start.formatted(.iso8601))"},"end":{"dateTime":"\#(end.formatted(.iso8601))"}}"#
    }

    func googleBusy(_ calendars: [String], from start: Date, to end: Date, in zone: TimeZone) async throws -> [(start: String, end: String)] {
        let items = calendars.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
        let body = #"{"timeMin":"\#(start.formatted(.iso8601))","timeMax":"\#(end.formatted(.iso8601))","timeZone":"\#(zone.identifier)","items":[\#(items)]}"#
        var busy: [(start: String, end: String)] = []
        for (_, entry) in try await google.call("POST", "freeBusy", body: body).object["calendars"] as? [String: Object] ?? [:] {
            for interval in entry["busy"] as? [Object] ?? [] {
                busy.append((try #require(interval["start"] as? String), try #require(interval["end"] as? String)))
            }
        }
        return busy
    }

    @Test func theDefaultTimeZoneIsTheOneInGoogleSettings() async throws {
        let theirs = try await google.get("users/me/settings/timezone")["value"] as? String
        #expect(try await google.moneta.calendars.timeZone().identifier == theirs)
    }

    @Test func busyTimesPrintAsGooglePrintsThemInEveryZone() async throws {
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 3600).rounded(.down) * 3600 + 3 * 86400)
        let end = start.addingTimeInterval(3600)
        try await withEvents([timed(start, end)]) {
            let (from, to) = (start.addingTimeInterval(-3600), end.addingTimeInterval(3600))
            let busy = try await google.moneta.findTime.freeBusy(of: [testCalendar, unreadable], from: from, to: to)
            #expect(busy.calendars[unreadable]?.errors?.first?.reason == "notFound")
            for name in ["Asia/Kolkata", "Pacific/Kiritimati", "Etc/GMT+12", "America/Los_Angeles", "UTC"] {
                let zone = TimeZone(identifier: name)!
                let ours = (busy.calendars[testCalendar]?.busy ?? []).map { "\($0.start.formatted(in: zone)) \($0.end.formatted(in: zone))" }
                #expect(ours == (try await googleBusy([testCalendar], from: from, to: to, in: zone)).map { "\($0.start) \($0.end)" })
            }
        }
    }

    @Test func everyFreeQuarterHourIsFreeAtGoogleAcrossCalendars() async throws {
        let zone = TimeZone(identifier: "Asia/Kathmandu")!
        let week = Int.random(in: 0..<50)
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            Calendar.gregorian(zone).date(from: DateComponents(year: 2028, month: 1, day: 3 + 7 * week + day, hour: hour, minute: minute))!
        }
        func allDay(_ day: Int, _ transparency: String) -> String {
            let style = Date.ISO8601FormatStyle(timeZone: zone).year().month().day()
            return #"{"summary":"Moneta e2e find time","transparency":"\#(transparency)","start":{"date":"\#(at(day, 0).formatted(style))"},"end":{"date":"\#(at(day + 1, 0).formatted(style))"}}"#
        }
        let bodies = [
            timed(at(0, 10, 7), at(0, 11, 20)), timed(at(1, 10), at(1, 11)), timed(at(1, 10, 30), at(1, 12)),
            timed(at(2, 13), at(2, 14)), timed(at(2, 14), at(2, 15)), allDay(3, "opaque"), allDay(4, "transparent"),
        ]
        let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
        try await withEvents(bodies) {
            let busy = try await googleBusy([testCalendar, "primary"], from: at(0, 0), to: at(5, 0), in: zone).map {
                (start: try Date($0.start, strategy: .iso8601), end: try Date($0.end, strategy: .iso8601))
            }
            #expect(busy.contains { $0.end.timeIntervalSince($0.start) >= 86_400 }, "the busy all-day event blocks a whole day")
            let times = try await google.moneta.findTime.slots(
                of: [testCalendar, "primary", unreadable], from: at(0, 0), to: at(5, 0), length: 30, hours: .workday, days: weekdays, in: zone)
            #expect(times.unknown == [unreadable: "notFound"])

            var ours: [Date] = []
            for slot in times.slots {
                var cell = slot.start
                while cell.addingTimeInterval(900) <= slot.end {
                    ours.append(cell)
                    cell.addTimeInterval(900)
                }
            }
            var theirs: [Date] = []
            for day in 0..<5 {
                var run: [Date] = []
                for step in 0..<32 {
                    let cell = at(day, 9).addingTimeInterval(Double(step) * 900)
                    let taken = busy.contains { $0.start < cell.addingTimeInterval(900) && cell < $0.end }
                    if !taken { run.append(cell) }
                    if taken || step == 31 {
                        if run.count >= 2 { theirs += run }
                        run = []
                    }
                }
            }
            #expect(ours == theirs)

            let nobody = try await google.moneta.findTime.slots(
                of: [unreadable], from: at(0, 0), to: at(5, 0), length: 30, hours: .workday, days: weekdays, in: zone)
            #expect(nobody.slots.isEmpty && nobody.unknown == [unreadable: "notFound"])
        }
    }
}
