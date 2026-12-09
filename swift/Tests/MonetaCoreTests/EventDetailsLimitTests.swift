import Foundation
@testable import MonetaCore
import Testing

struct EventDetailsLimitTests {
    static let attachment = Attachment(url: URL(string: "https://example.com/a.pdf")!)

    @Test func `the limits hold at their edge and fail one past it`() throws {
        _ = try AttachmentList(Array(repeating: Self.attachment, count: 25))
        _ = try ReminderSet(Array(repeating: Reminder(.popup, minutesBefore: 40_320), count: 5))
        _ = try Reminder(.email, minutesBefore: 0)

        #expect(throws: DomainError.tooManyAttachments(26)) { try AttachmentList(Array(repeating: Self.attachment, count: 26)) }
        #expect(throws: DomainError.tooManyReminders(6)) {
            try ReminderSet(Array(repeating: Reminder(.popup, minutesBefore: 1), count: 6))
        }
        #expect(throws: DomainError.reminderOutOfRange(minutes: 40_321)) { try Reminder(.popup, minutesBefore: 40_321) }
        #expect(throws: DomainError.reminderOutOfRange(minutes: -1)) { try Reminder(.popup, minutesBefore: -1) }
    }

    @Test func `200 guests are accepted and 201 are not`() async throws {
        let harness = try await Harness()
        var draft = try Harness.draft()
        draft.attendees = (1...200).map { Attendee(email: EmailAddress("guest\($0)@example.com")!) }

        let id = try await harness.create(draft)

        #expect(try #require(harness.fake.event(id)).attendees.count == 201)
        draft.attendees.append(Attendee(email: EmailAddress("extra@example.com")!))
        await #expect(throws: MonetaError.tooManyGuests(201)) { try await harness.moneta.send(.event(.create(draft))) }
    }

    @Test(arguments: [
        EventKind.focusTime(FocusTime(doNotDisturb: true, autoDecline: .none)),
        .outOfOffice(OutOfOffice(autoDecline: .none)),
        .workingLocation(.home),
    ])
    func `a special kind is rejected off the primary calendar`(kind: EventKind) async throws {
        let harness = try await Harness()
        var draft = try Harness.draft(in: Harness.team.id)
        draft.kind = kind

        await #expect(throws: MonetaError.specialKindNeedsPrimaryCalendar(kind.name)) {
            try await harness.moneta.send(.event(.create(draft)))
        }
    }

    @Test(arguments: [
        EventKind.focusTime(FocusTime(doNotDisturb: true, autoDecline: .none)),
        .workingLocation(.home),
    ])
    func `the provider also rejects a special kind off the primary calendar`(kind: EventKind) async throws {
        let fake = try FakeCalendarProvider(file: nil, calendars: [FakeCalendarProvider.primary, Harness.team])
        let event = Event(id: .generate(), calendar: Harness.team.id, title: "Heads down", time: try Harness.draft().time, kind: kind)

        await #expect(throws: ProviderError.rejected("Only the primary calendar can hold \(kind.name) events.")) {
            try await fake.perform(.insert(event, notify: .none))
        }
    }

    @Test func `the provider rejects a guest list over 200 and an event from Gmail`() async throws {
        let fake = try FakeCalendarProvider(file: nil)
        let time = try Harness.draft().time
        var crowded = Event(id: .generate(), calendar: Harness.primary, title: "Crowd", time: time)
        crowded.attendees = (0...200).map { Attendee(email: EmailAddress("guest\($0)@example.com")!) }
        let gmail = Event(id: .generate(), calendar: Harness.primary, title: "Flight", time: time, kind: .fromGmail)

        await #expect(throws: ProviderError.rejected("An event holds at most 200 guests.")) {
            try await fake.perform(.insert(crowded, notify: .none))
        }
        await #expect(throws: ProviderError.rejected("Google cannot create fromGmail events.")) {
            try await fake.perform(.insert(gmail, notify: .none))
        }
    }
}
