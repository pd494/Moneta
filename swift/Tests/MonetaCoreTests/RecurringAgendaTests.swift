import Foundation
@testable import MonetaCore
import Testing

struct RecurringAgendaTests {
    @Test func `a pull brings in a moved and a cancelled occurrence, and both keep their original keys`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let other = try await harness.anotherDevice()
        try await other.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-03 09:00"), .this)) { event in
            event.title = "Moved"
            event.time = Harness.halfHour(at: "2026-11-04 15:00")
        }))
        harness.fake.cancelRemotely(Harness.key(id, "2026-11-17 09:00"))

        try await harness.moneta.syncNow()

        #expect(try await harness.schedule() == [
            "10-20 09:00 Standup", "10-27 09:00 Standup", "11-04 15:00 Moved", "11-10 09:00 Standup", "11-24 09:00 Standup",
        ])
        let agenda = try #require(await harness.moneta.agenda(in: Harness.autumn).first { _ in true })
        #expect(agenda.occurrences.map(\.id) == ["10-20", "10-27", "11-03", "11-10", "11-24"].map {
            OccurrenceID.instance(Harness.key(id, "2026-\($0) 09:00"))
        })
    }

    @Test func `an occurrence moved past the end of its series still shows in a later range`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        try await harness.moneta.send(.event(.edit(.occurrence(Harness.key(id, "2026-11-24 09:00"), .this)) {
            $0.time = Harness.halfHour(at: "2027-02-02 09:00")
        }))

        let february = DateInterval(start: Harness.newYork("2027-02-01 00:00"), duration: 7 * 86_400)
        #expect(try await harness.schedule(february) == ["02-02 09:00 Standup"])
        #expect(try await harness.schedule(february, on: harness.anotherDevice()) == ["02-02 09:00 Standup"])
    }

    @Test func `one occurrence can be read by its key`() async throws {
        let harness = try await Harness()
        let id = try await harness.createSeries()
        let key = Harness.key(id, "2026-11-10 09:00")

        let occurrence = try #require(await harness.moneta.event(key).first { _ in true } ?? nil)

        #expect(occurrence.id == .instance(key))
        #expect(occurrence.time == Harness.halfHour(at: "2026-11-10 09:00"))
        #expect(await harness.moneta.event(Harness.key(id, "2026-12-01 09:00")).first { _ in true } == .some(nil))
    }
}
