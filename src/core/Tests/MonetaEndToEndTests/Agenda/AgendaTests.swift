import Foundation
import Testing

@testable import Moneta

actor Seen {
    var pushedCalendars: Set<String> = []
    var resyncedIDs: Set<String> = []
    var refreshes = 0
    var failure: (any Error)?

    func fail(_ error: any Error) {
        failure = error
    }

    func record(_ notice: JSON, _ days: [AgendaDay]) {
        refreshes += 1
        if case .array(let ids)? = notice["calendars"] { pushedCalendars.formUnion(ids.compactMap(\.string)) }
        guard notice["type"]?.string == "resync" else { return }
        for day in days { resyncedIDs.formUnion(day.events.map(\.id)) }
    }
}

@Suite(.enabled(if: hasSession), .serialized, .timeLimit(.minutes(12)))
struct AgendaEndToEndTests {
    let google: Google
    let la = TimeZone(identifier: "America/Los_Angeles")!

    init() async throws {
        google = try await Google()
    }

    func days(_ agenda: [AgendaDay], showing id: String) -> [String] {
        agenda.filter { $0.events.contains { $0.id == id } }.map(\.date)
    }

    @Test func eventsShowOnEveryDayTheyCover() async throws {
        try await google.scoped { made in
            let night = try await google.create(
                made, "Moneta e2e night", start: at("2035-09-05 22:00", "America/Los_Angeles"),
                edit { $0.end = at("2035-09-06 02:00", "America/Los_Angeles"); $0.startZone = la })
            let trip = try await google.create(
                made, "Moneta e2e trip", start: at("2035-09-10", "America/Los_Angeles"),
                edit { $0.end = at("2035-09-13", "America/Los_Angeles"); $0.allDay = true })

            let calendar = try await google.moneta.calendars.weekCalendar(in: la)
            let month = try await google.moneta.agenda.days(.month, around: at("2035-09-15", "America/Los_Angeles"), in: calendar, showDeclined: false)
            #expect(days(month, showing: night.id) == ["2035-09-05", "2035-09-06"])
            #expect(days(month, showing: trip.id) == ["2035-09-10", "2035-09-11", "2035-09-12"])
        }
    }

    @Test func aWeekStartsOnTheDayInTheGoogleSetting() async throws {
        let setting = try await google.get("users/me/settings/weekStart")
        let weekStart = try #require(value(setting, "value").flatMap { Int($0) })
        let calendar = try await google.moneta.calendars.weekCalendar(in: la)
        let week = try await google.moneta.agenda.days(.week, around: at("2035-09-05", "America/Los_Angeles"), in: calendar, showDeclined: false)
        #expect(week.count == 7)
        #expect(Calendar.gregorian(la).component(.weekday, from: at(week[0].date, "America/Los_Angeles")) == weekStart + 1)
    }

    @Test func watchRefreshesWhenGooglePushesAndOnATimerForACalendarGoogleDoesNotPushFor() async throws {
        try await google.scoped { made in
            let me = try #require(try await google.moneta.backend.accounts().first { $0.kind == .google }?.email)
            let seen = Seen()
            let moneta = google.moneta
            let week = at("2035-11-05", "America/Los_Angeles")
            let calendar = try await moneta.calendars.weekCalendar(in: la)
            let watching = Task {
                do {
                    try await moneta.liveUpdates.watch({ notice in
                        await seen.record(notice, try await moneta.agenda.days(.week, around: week, in: calendar, showDeclined: false))
                    }, onRetry: { _, _ in })
                } catch {
                    await seen.fail(error)
                }
            }
            defer { watching.cancel() }

            try await waitFor(seen) { await $0.refreshes > 0 }
            let announced = try await moneta.events.create(in: me, edit {
                $0.title = "Moneta e2e announce"
                $0.start = at("2035-11-05 09:00", "America/Los_Angeles")
            })
            do {
                let quiet = try await google.create(made, "Moneta e2e watch", start: at("2035-11-06 09:00", "America/Los_Angeles"))
                try await waitFor(seen) { await $0.pushedCalendars.contains(me) }
                try await waitFor(seen) { await $0.resyncedIDs.contains(quiet.id) }
            } catch {
                try? await moneta.events.delete(announced.id, in: me)
                throw error
            }
            try await moneta.events.delete(announced.id, in: me)
        }
    }

    func waitFor(_ seen: Seen, _ condition: (Seen) async -> Bool) async throws {
        for _ in 0..<600 {
            if let failure = await seen.failure { throw failure }
            if await condition(seen) { return }
            try await Task.sleep(for: .seconds(1))
        }
        Issue.record("no change notice arrived within 600 seconds")
    }
}
