import Foundation
@testable import MonetaCore
import Testing

struct EventDetailsRoundTripTests {
    struct Field: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let set: @Sendable (inout EventDraft) -> Void
        let holds: @Sendable (Event) -> Bool
    }

    static let ana = EmailAddress("ana@example.com")!
    static let bo = EmailAddress("bo@example.com")!

    static let fields = [
        Field(testDescription: "guests", set: {
            $0.attendees = [Attendee(email: ana), Attendee(email: bo, isOptional: true)]
        }, holds: { event in
            event.attendees.filter { !$0.isSelf }.map(\.email) == [ana, bo] && event.attendees.last?.isOptional == true
        }),
        Field(testDescription: "guest permissions", set: {
            $0.guestPermissions.canModify = true
            $0.guestPermissions.canInviteOthers = false
            $0.guestPermissions.canSeeGuestList = false
        }, holds: {
            $0.guestPermissions.canModify && !$0.guestPermissions.canInviteOthers && !$0.guestPermissions.canSeeGuestList
        }),
        Field(testDescription: "reminders", set: {
            $0.reminders = .custom(try! ReminderSet([Reminder(.popup, minutesBefore: 10), Reminder(.email, minutesBefore: 40_320)]))
        }, holds: {
            $0.reminders == .custom(try! ReminderSet([Reminder(.popup, minutesBefore: 10), Reminder(.email, minutesBefore: 40_320)]))
        }),
        Field(testDescription: "no reminders", set: { $0.reminders = .custom(try! ReminderSet([])) }, holds: {
            $0.reminders == .custom(try! ReminderSet([]))
        }),
        Field(testDescription: "visibility", set: { $0.visibility = .private }, holds: { $0.visibility == .private }),
        Field(testDescription: "availability", set: { $0.availability = .free }, holds: { $0.availability == .free }),
        Field(testDescription: "palette color", set: { $0.appearance = .palette(ColorKey(name: "tomato")!) }, holds: {
            $0.appearance == .palette(ColorKey("11"))
        }),
        Field(testDescription: "label", set: { $0.appearance = .label(LabelID("focus")!) }, holds: {
            $0.appearance == .label(LabelID("focus")!)
        }),
        Field(testDescription: "attachments", set: {
            $0.attachments = try! AttachmentList([Attachment(url: URL(string: "https://example.com/a.pdf")!, title: "A")])
        }, holds: { $0.attachments.items.map(\.url.absoluteString) == ["https://example.com/a.pdf"] }),
        Field(testDescription: "a Meet request", set: { $0.conference = .requested(.googleMeet) }, holds: { event in
            guard case .ready(.googleMeet, let join, let entryPoints, _) = event.conference else { return false }
            return join.host == "meet.google.com" && entryPoints.contains { $0.kind == .phone && $0.pin != nil }
        }),
        Field(testDescription: "a link", set: { $0.conference = .link(URL(string: "https://zoom.example/j/1")!) }, holds: {
            $0.conference == .link(URL(string: "https://zoom.example/j/1")!)
        }),
        Field(testDescription: "location and notes", set: { $0.location = "4B"; $0.notes = "Bring slides" }, holds: {
            $0.location == "4B" && $0.notes == "Bring slides"
        }),
    ]

    @Test(arguments: fields)
    func `a created field reaches the provider and comes back through the agenda`(field: Field) async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        field.set(&draft)

        let id = try await harness.create(draft)

        #expect(try field.holds(#require(harness.fake.event(id))))
        let shown = try #require(try await harness.agenda().first)
        #expect(field.holds(shown.event))
        #expect(shown.sync == .synced)
    }

    @Test func `an edit sends every touched detail field in one patch`() async throws {
        let harness = try await Harness()
        let id = try await harness.create()

        try await harness.edit(id) {
            $0.attendees = [Attendee(email: Self.ana)]
            $0.reminders = .custom(try! ReminderSet([Reminder(.popup, minutesBefore: 5)]))
            $0.visibility = .public
            $0.availability = .free
            $0.conference = .requested(.googleMeet)
            $0.appearance = .palette(ColorKey("3"))
        }

        let stored = try #require(harness.fake.event(id))
        #expect(stored.attendees.map(\.email.rawValue) == ["me@example.com", "ana@example.com"])
        #expect(stored.visibility == .public)
        #expect(stored.availability == .free)
        #expect(stored.appearance == .palette(ColorKey("3")))
        guard case .ready = stored.conference else {
            Issue.record("The Meet request was not resolved.")
            return
        }
        #expect(try await harness.agenda().first?.event == stored)
    }

    @Test func `adding a guest keeps the answers other guests already gave`() async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.attendees = [Attendee(email: Self.ana)]
        let id = try await harness.create(draft)
        harness.fake.mutateRemotely(id) { event in
            event.attendees = event.attendees.map { $0.email == Self.ana ? Attendee(email: Self.ana, response: Response(.accepted)) : $0 }
        }
        try await harness.moneta.syncNow()

        try await harness.edit(id) { $0.attendees.append(Attendee(email: Self.bo)) }

        let answers = try #require(harness.fake.event(id)).attendees.map { "\($0.email.rawValue) \($0.response.answer.rawValue)" }
        #expect(answers == ["me@example.com accepted", "ana@example.com accepted", "bo@example.com needsAction"])
    }

    @Test func `a Teams request fails at the provider`() async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.conference = .requested(.teams)

        _ = try await harness.create(draft)

        #expect(try await harness.status().failed == 1)
    }
}
