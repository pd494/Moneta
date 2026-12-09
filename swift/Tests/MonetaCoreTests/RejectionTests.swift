import Foundation
@testable import MonetaCore
import Testing

struct RejectionTests {
    struct Tamper: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let error: MonetaError
        let change: @Sendable (inout Event) -> Void

        static let all = [
            Tamper(testDescription: "id", error: .identityIsFixed) {
                $0 = Event(id: EventID.generate(), calendar: $0.calendar, title: $0.title, time: $0.time)
            },
            Tamper(testDescription: "calendar", error: .identityIsFixed) {
                $0 = Event(id: $0.id, calendar: Harness.team.id, title: $0.title, time: $0.time)
            },
            Tamper(testDescription: "role", error: .identityIsFixed) {
                $0 = Event(id: $0.id, calendar: $0.calendar, role: .exception(of: $0.id, originalStart: .instant(Harness.tenth)),
                           title: $0.title, time: $0.time)
            },
            Tamper(testDescription: "kind case", error: .kindIsFixed) {
                $0.kind = .focusTime(FocusTime(doNotDisturb: true, autoDecline: .none))
            },
        ]
    }

    @Test(arguments: Tamper.all)
    func `an edit cannot change identity or kind case`(tamper: Tamper) async throws {
        let harness = try await Harness()
        let id = try await harness.create()

        await #expect(throws: tamper.error) { try await harness.edit(id, tamper.change) }
        #expect(try await harness.agenda().map(\.sync) == [.synced])
    }

    struct Limit: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let error: MonetaError
        let change: @Sendable (inout EventDraft) -> Void

        static let all = [
            Limit(testDescription: "201 guests", error: .tooManyGuests(201)) { draft in
                draft.attendees = (0...200).map { Attendee(email: EmailAddress("guest\($0)@example.com")!) }
            },
            Limit(testDescription: "focus time off the primary calendar", error: .specialKindNeedsPrimaryCalendar(.focusTime)) {
                $0.calendar = Harness.team.id
                $0.kind = .focusTime(FocusTime(doNotDisturb: false, autoDecline: .none))
            },
            Limit(testDescription: "all-day focus time", error: .kindRejectsTime(.focusTime)) {
                $0.kind = .focusTime(FocusTime(doNotDisturb: false, autoDecline: .none))
                $0.time = .allDay(DayRange(day: CivilDate(year: 2026, month: 12, day: 10)!))
            },
            Limit(testDescription: "an event from Gmail", error: .kindCannotBeCreated(.fromGmail)) { $0.kind = .fromGmail },
        ]
    }

    @Test(arguments: Limit.all)
    func `a create outside the limits is rejected`(limit: Limit) async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        limit.change(&draft)

        await #expect(throws: limit.error) { try await harness.moneta.send(.event(.create(draft))) }
        #expect(try await harness.agenda().isEmpty)
    }

    @Test func `an edit of one occurrence waits for recurring support`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()
        let key = OccurrenceKey(series: id, originalStart: .instant(Harness.tenth))

        await #expect(throws: MonetaError.unsupported(.recurringEvents)) {
            try await harness.moneta.send(.event(.edit(.occurrence(key, .all)) { $0.title = "x" }))
        }
    }
}
