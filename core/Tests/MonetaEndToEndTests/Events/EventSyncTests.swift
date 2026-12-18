import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct EventSyncTests {
    let google: Google
    let cache: EventCache
    let la = "America/Los_Angeles"

    init() async throws {
        google = try await Google()
        cache = try EventCache()
    }

    func synced() async throws -> [Event] {
        for try await _ in google.moneta.events.everyCalendar(cachedIn: cache) {}
        return try await cache.read().events.filter { $0.calendar == testCalendar }
    }

    @Test func aSyncStoresAnEventThenItsEditThenItsDeletion() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e sync", start: at("2027-03-03 09:00", la))
            let stored = try #require(try await synced().first { $0.id == event.id })
            #expect(stored.summary == "Moneta e2e sync")
            #expect(stored.color != nil)
            #expect(try await cache.read().calendars.contains { $0.id == testCalendar })
            #expect(try await cache.token(of: testCalendar) != nil)

            _ = try await google.moneta.events.edit(event.id, in: testCalendar, edit { $0.title = "Moneta e2e sync renamed" })
            #expect(try await synced().filter { $0.id == event.id }.map(\.summary) == ["Moneta e2e sync renamed"])

            try await google.moneta.events.delete(event.id, in: testCalendar)
            #expect(try await synced().contains { $0.id == event.id } == false)
        }
    }

    @Test func aSyncKeepsACancelledOccurrenceThenDropsTheDeletedSeries() async throws {
        try await google.scoped { made in
            let zone = try #require(TimeZone(identifier: la))
            let series = try await google.create(
                made, "Moneta e2e sync weekly", start: at("2027-03-01 09:00", la),
                edit {
                    $0.startZone = zone
                    $0.recurrence = ["RRULE:FREQ=WEEKLY;COUNT=4"]
                })
            #expect(try await synced().contains { $0.id == series.id })

            let instances = try await google.items(google.eventPath(series.id) + "/instances").compactMap { value($0, "id") }.sorted()
            try #require(instances.count == 4)
            try await google.moneta.events.delete(instances[1], in: testCalendar)
            let kept = try await synced().filter { $0.id == series.id || $0.recurringEventId == series.id }
            #expect(Set(kept.map(\.id)) == [series.id, instances[1]])
            let march = DateInterval(start: at("2027-03-01 00:00", la), end: at("2027-03-29 00:00", la))
            #expect(
                Occurrences(kept, zone: zone).occurrences(in: march).map(\.start)
                    == [at("2027-03-01 09:00", la), at("2027-03-15 09:00", la), at("2027-03-22 09:00", la)])

            try await google.moneta.events.delete(series.id, in: testCalendar)
            #expect(try await synced().contains { $0.id == series.id || $0.recurringEventId == series.id } == false)
        }
    }
}
