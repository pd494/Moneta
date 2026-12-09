import Foundation
@testable import MonetaCore
import Testing

struct EventDetailsKindTests {
    static let focus = EventKind.focusTime(FocusTime(doNotDisturb: true, autoDecline: .none))
    static let day = EventTime.allDay(DayRange(day: CivilDate(year: 2026, month: 12, day: 10)!))

    @Test func `a working location is forced public and free, and a focus event is forced busy`() async throws {
        let harness = try await Harness()
        var location = try Harness.draft()
        location.kind = .workingLocation(.home)
        location.visibility = .private
        location.availability = .busy
        var focus = try Harness.draft()
        focus.kind = Self.focus
        focus.availability = .free

        let locationEvent = try #require(harness.fake.event(try await harness.create(location)))
        let focusEvent = try #require(harness.fake.event(try await harness.create(focus)))

        #expect(locationEvent.visibility == .public)
        #expect(locationEvent.availability == .free)
        #expect(focusEvent.availability == .busy)
    }

    @Test func `a birthday cannot carry a field outside its allowlist`() async throws {
        let harness = try await Harness()
        var draft = EventDraft(calendar: Harness.primary, title: "Sam", time: Self.day)
        draft.kind = .birthday(Birthday(kind: .birthday))
        draft.location = "Cake room"

        await #expect(throws: MonetaError.fieldNotEditable(.location, .birthday)) {
            try await harness.moneta.send(.event(.create(draft)))
        }
        draft.location = nil
        draft.reminders = .custom(try ReminderSet([Reminder(.popup, minutesBefore: 60)]))
        let stored = try #require(harness.fake.event(try await harness.create(draft)))
        #expect(stored.visibility == .private)
        #expect(stored.availability == .free)
    }

    struct Forbidden: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let kind: EventKind
        let field: EventField
        let change: @Sendable (inout Event) -> Void

        static let all = [
            Forbidden(testDescription: "ooo availability", kind: .outOfOffice(OutOfOffice(autoDecline: .none)), field: .availability) {
                $0.availability = .free
            },
            Forbidden(testDescription: "focus availability", kind: EventDetailsKindTests.focus, field: .availability) {
                $0.availability = .free
            },
            Forbidden(testDescription: "working location visibility", kind: .workingLocation(.home), field: .visibility) {
                $0.visibility = .private
            },
        ]
    }

    @Test(arguments: Forbidden.all)
    func `an edit that touches a field the kind forbids is rejected`(forbidden: Forbidden) async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.kind = forbidden.kind
        let id = try await harness.create(draft)

        await #expect(throws: MonetaError.fieldNotEditable(forbidden.field, forbidden.kind.name)) {
            try await harness.edit(id, forbidden.change)
        }
        #expect(try await harness.outbox().isEmpty)
    }

    @Test func `a focus event keeps its kind, takes payload edits, and refuses another kind`() async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.kind = Self.focus
        let id = try await harness.create(draft)
        let declining = EventKind.focusTime(FocusTime(doNotDisturb: false, autoDecline: .allConflicts, declineMessage: "Heads down"))

        try await harness.edit(id) { $0.kind = declining }
        #expect(harness.fake.event(id)?.kind == declining)

        await #expect(throws: MonetaError.kindIsFixed) {
            try await harness.edit(id) { $0.kind = .outOfOffice(OutOfOffice(autoDecline: .none)) }
        }
        await #expect(throws: MonetaError.kindIsFixed) { try await harness.edit(id) { $0.kind = .standard } }
    }

    struct GmailEdit: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let field: EventField
        let change: @Sendable (inout Event) -> Void

        static let allowed = [
            GmailEdit(testDescription: "color", field: .appearance) { $0.appearance = .palette(ColorKey("5")) },
            GmailEdit(testDescription: "reminders", field: .reminders) { $0.reminders = .custom(try! ReminderSet([])) },
            GmailEdit(testDescription: "visibility", field: .visibility) { $0.visibility = .private },
            GmailEdit(testDescription: "availability", field: .availability) { $0.availability = .free },
            GmailEdit(testDescription: "status", field: .status) { $0.status = .tentative },
        ]

        static let refused = [
            GmailEdit(testDescription: "title", field: .title) { $0.title = "x" },
            GmailEdit(testDescription: "location", field: .location) { $0.location = "x" },
            GmailEdit(testDescription: "notes", field: .notes) { $0.notes = "x" },
            GmailEdit(testDescription: "guest permissions", field: .guestPermissions) { $0.guestPermissions.canModify = true },
            GmailEdit(testDescription: "conference", field: .conference) { $0.conference = .requested(.googleMeet) },
        ]
    }

    private func gmailEvent() async throws -> (Harness, EventID) {
        let harness = try await Harness()
        let event = Event(id: .generate(), calendar: Harness.primary, title: "Flight", time: try Harness.draft().time, kind: .fromGmail)
        harness.fake.deliverRemotely(event)
        try await harness.moneta.syncNow()
        return (harness, event.id)
    }

    @Test(arguments: GmailEdit.allowed)
    func `an event from Gmail takes an edit to an allowlisted field`(edit: GmailEdit) async throws {
        let (harness, id) = try await gmailEvent()
        let before = try #require(harness.fake.event(id))

        try await harness.edit(id, edit.change)

        var expected = before
        edit.change(&expected)
        #expect(harness.fake.event(id) == expected)
    }

    @Test(arguments: GmailEdit.refused)
    func `an event from Gmail refuses an edit outside the allowlist`(edit: GmailEdit) async throws {
        let (harness, id) = try await gmailEvent()

        await #expect(throws: MonetaError.fieldNotEditable(edit.field, .fromGmail)) { try await harness.edit(id, edit.change) }
        #expect(try await harness.outbox().isEmpty)
    }
}
