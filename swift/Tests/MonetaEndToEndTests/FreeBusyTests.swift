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

@Suite(.enabled(if: hasSession))
struct FindTimeTests {
    let google: Google
    let week = Int.random(in: 0..<50)
    let weekdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    let unreadable = "nobody-e2e@example.com"

    init() async throws {
        google = try await Google()
    }

    func at(_ day: Int, _ hour: Int, _ minute: Int = 0, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2028, month: 1, day: 3 + 7 * week + day, hour: hour, minute: minute))!
    }

    func timed(_ start: Date, _ end: Date) -> String {
        #"{"summary":"Moneta e2e find time","start":{"dateTime":"\#(start.formatted(.iso8601))"},"end":{"dateTime":"\#(end.formatted(.iso8601))"}}"#
    }

    func allDay(_ day: Int, transparency: String, in zone: TimeZone) -> String {
        let style = Date.ISO8601FormatStyle(timeZone: zone).year().month().day()
        let start = at(day, 0, in: zone).formatted(style)
        let end = at(day + 1, 0, in: zone).formatted(style)
        return #"{"summary":"Moneta e2e find time","transparency":"\#(transparency)","start":{"date":"\#(start)"},"end":{"date":"\#(end)"}}"#
    }

    func withEvents(_ bodies: [String], _ check: () async throws -> Void) async throws {
        let path = "calendars/\(google.moneta.segment(testCalendar))/events"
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

    func googleBusy(_ calendars: [String], from start: Date, to end: Date) async throws -> [(start: Date, end: Date)] {
        let items = calendars.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
        let body = #"{"timeMin":"\#(start.formatted(.iso8601))","timeMax":"\#(end.formatted(.iso8601))","items":[\#(items)]}"#
        let reply = try await google.call("POST", "freeBusy", body: body).object
        var busy: [(start: Date, end: Date)] = []
        for (_, entry) in reply["calendars"] as? [String: Object] ?? [:] {
            for interval in entry["busy"] as? [Object] ?? [] {
                busy.append((try Date(try #require(interval["start"] as? String), strategy: .iso8601), try Date(try #require(interval["end"] as? String), strategy: .iso8601)))
            }
        }
        return busy
    }

    @Test func slotsAvoidTheEventsGoogleStores() async throws {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        func range(_ day: Int, _ from: Int, _ to: Int) -> String {
            "\(at(day, from, in: zone).formatted(in: zone)) \(at(day, to, in: zone).formatted(in: zone))"
        }
        let bodies = [
            timed(at(1, 10, in: zone), at(1, 11, in: zone)), timed(at(1, 10, 30, in: zone), at(1, 12, in: zone)),
            timed(at(2, 13, in: zone), at(2, 14, in: zone)), timed(at(2, 14, in: zone), at(2, 15, in: zone)),
            allDay(3, transparency: "opaque", in: zone), allDay(4, transparency: "transparent", in: zone),
        ]
        try await withEvents(bodies) {
            let start = at(0, 0, in: zone)
            let end = at(5, 0, in: zone)
            let busy = try await googleBusy([testCalendar], from: start, to: end)
            #expect(busy.count == 3)
            #expect(busy.contains { $0.start == at(3, 0, in: zone) && $0.end == at(4, 0, in: zone) })

            let times = try await google.moneta.findTime(
                of: [testCalendar, unreadable], from: start, to: end, length: 30, hours: .workday, days: weekdays, in: zone)
            #expect(times.slots.map { "\($0.start.formatted(in: zone)) \($0.end.formatted(in: zone))" } == [range(0, 9, 17), range(1, 9, 10), range(1, 12, 17), range(2, 9, 13), range(2, 15, 17), range(4, 9, 17)])
            #expect(times.unknown == [unreadable: "notFound"])

            let tooLong = try await google.moneta.findTime(
                of: [testCalendar], from: start, to: end, length: 481, hours: .workday, days: weekdays, in: zone)
            #expect(tooLong.slots.isEmpty)

            let nobody = try await google.moneta.findTime(
                of: [unreadable], from: start, to: end, length: 30, hours: .workday, days: weekdays, in: zone)
            #expect(nobody.slots.isEmpty)
            #expect(nobody.unknown == [unreadable: "notFound"])
        }
    }

    @Test func everyFreeQuarterHourIsFreeAtGoogleAcrossCalendars() async throws {
        let zone = TimeZone(identifier: "Asia/Kathmandu")!
        let bodies = [timed(at(0, 10, 7, in: zone), at(0, 11, 20, in: zone)), timed(at(2, 9, in: zone), at(2, 16, 45, in: zone))]
        try await withEvents(bodies) {
            let start = at(0, 0, in: zone)
            let end = at(5, 0, in: zone)
            let busy = try await googleBusy([testCalendar, "primary"], from: start, to: end)
            let times = try await google.moneta.findTime(
                of: [testCalendar, "primary"], from: start, to: end, length: 30, hours: .workday, days: weekdays, in: zone)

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
                    let cell = at(day, 9, in: zone).addingTimeInterval(Double(step) * 900)
                    let taken = busy.contains { $0.start < cell.addingTimeInterval(900) && cell < $0.end }
                    if !taken { run.append(cell) }
                    if taken || step == 31 {
                        if run.count >= 2 { theirs += run }
                        run = []
                    }
                }
            }
            #expect(ours == theirs)
            #expect(!ours.isEmpty)
        }
    }
}
