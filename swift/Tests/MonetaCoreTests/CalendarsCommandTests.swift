import Foundation
@testable import MonetaCore
import Testing

extension Harness {
    func calendars() async throws -> [CalendarEntry] {
        try #require(await moneta.calendars().first { _ in true })
    }

    func calendar(_ remote: String) async throws -> CalendarEntry? {
        try await calendars().first { $0.id.remote == remote }
    }

    func createCalendar(_ name: String) async throws -> CalendarEntry {
        let known = Set(try await calendars().map(\.id))
        try await moneta.send(.calendar(.create(CalendarDraft(name: name, timeZone: Self.zurich))))
        return try #require(try await calendars().first { !known.contains($0.id) })
    }

    func rules(of calendar: CalendarID) async throws -> [AclRule] {
        try await moneta.sharing(of: calendar)
    }

    func remoteEventCalendars() async throws -> [String: String] {
        try await store.read { reader in
            Dictionary(uniqueKeysWithValues: try RemoteEventRow.fetchAll(reader.db).map { ($0.id, $0.calendar) })
        }
    }
}

struct CalendarsCommandTests {
    @Test func `a created calendar is owned by the user and appears in the list`() async throws {
        let harness = try await Harness()

        let created = try await harness.createCalendar("Side project")

        #expect(created.name == "Side project")
        #expect(created.access == .owner)
        #expect(created.timeZone == Harness.zurich)
        #expect(!created.isPrimary)
        #expect(try await harness.fake.calendars().contains { $0.id == created.id })
    }

    @Test func `an owner edits shared and personal fields, and undo restores both`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        let color = try #require(CalendarColor("#0088AA"))

        let receipt = try await harness.moneta.send(.calendar(.edit(created.id) {
            $0.name = "Renamed"
            $0.notes = "Notes"
            $0.color = color
            $0.isHidden = true
            $0.notifications = [.agenda]
        }))

        let edited = try #require(try await harness.calendar(created.id.remote))
        #expect(edited.name == "Renamed")
        #expect(edited.notes == "Notes")
        #expect(edited.color?.description == "#0088aa")
        #expect(edited.isHidden)
        #expect(edited.notifications == [.agenda])

        try await harness.moneta.send(.undo(receipt.id))
        let restored = try #require(try await harness.calendar(created.id.remote))
        #expect(restored == created)
    }

    @Test func `a writer changes personal fields but not shared fields`() async throws {
        let harness = try await Harness()

        try await harness.moneta.send(.calendar(.edit(Harness.team.id) { $0.isHidden = true }))
        #expect(try await harness.calendar("team")?.isHidden == true)

        await #expect(throws: MonetaError.calendarNeedsOwner(Harness.team.id)) {
            try await harness.moneta.send(.calendar(.edit(Harness.team.id) { $0.name = "Mine" }))
        }
        #expect(try await harness.calendar("team")?.name == "Team")
    }

    @Test func `a calendar needs a name and at most five default reminders`() async throws {
        let harness = try await Harness()
        let reminder = try Reminder(.popup, minutesBefore: 10)

        await #expect(throws: MonetaError.invalidCalendar(.emptyCalendarName)) {
            try await harness.moneta.send(.calendar(.create(CalendarDraft(name: "  ", timeZone: Harness.zurich))))
        }
        await #expect(throws: MonetaError.invalidCalendar(.tooManyReminders(6))) {
            try await harness.moneta.send(.calendar(.edit(Harness.primary) { $0.defaultReminders = Array(repeating: reminder, count: 6) }))
        }
    }

    @Test func `deleting a calendar removes it and its events, and primary cannot be deleted`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        let kept = try await harness.create()
        let doomed = try await harness.create(Harness.draft(in: created.id))

        try await harness.moneta.send(.calendar(.delete(created.id)))

        #expect(try await harness.calendar(created.id.remote) == nil)
        #expect(try await harness.remoteEventCalendars() == [kept.rawValue: "primary"])
        #expect(try await harness.agenda().map(\.event.id) == [kept])
        #expect(doomed != kept)
        await #expect(throws: MonetaError.primaryCalendarIsFixed(Harness.primary)) {
            try await harness.moneta.send(.calendar(.delete(Harness.primary)))
        }
    }

    @Test func `clearing empties the primary calendar and keeps it, and a secondary calendar cannot be cleared`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        _ = try await harness.create()

        try await harness.moneta.send(.calendar(.clear(Harness.primary)))

        #expect(try await harness.calendar("primary") != nil)
        #expect(try await harness.agenda().isEmpty)
        try await harness.moneta.syncNow()
        #expect(try await harness.agenda().isEmpty)
        await #expect(throws: MonetaError.clearNeedsPrimaryCalendar(created.id)) {
            try await harness.moneta.send(.calendar(.clear(created.id)))
        }
    }

    @Test func `subscribing adds a read-only calendar and unsubscribing removes it`() async throws {
        let harness = try await Harness()
        let holidays = CalendarID(account: FakeCalendarProvider.account, remote: "holidays@group.calendar.moneta.test")

        let receipt = try await harness.moneta.send(.calendar(.subscribe(holidays)))
        let subscribed = try #require(try await harness.calendar(holidays.remote))
        #expect(subscribed.access == .reader)

        await #expect(throws: MonetaError.calendarIsReadOnly(holidays)) {
            try await harness.moneta.send(.event(.create(Harness.draft(in: holidays))))
        }
        try await harness.moneta.send(.undo(receipt.id))
        #expect(try await harness.calendar(holidays.remote) == nil)

        try await harness.moneta.send(.calendar(.subscribe(holidays)))
        try await harness.moneta.send(.calendar(.unsubscribe(holidays)))
        #expect(try await harness.calendar(holidays.remote) == nil)
        await #expect(throws: MonetaError.calendarIsOwned(Harness.primary)) {
            try await harness.moneta.send(.calendar(.unsubscribe(Harness.primary)))
        }
    }

    @Test func `subscribing to an id the provider does not know fails the op`() async throws {
        let harness = try await Harness()

        try await harness.moneta.send(.calendar(.subscribe(CalendarID(account: FakeCalendarProvider.account, remote: "nobody"))))

        #expect(try await harness.status().failed == 1)
        #expect(try await harness.calendars().count == 2)
    }

    @Test func `share adds a rule, a second share changes its role, and unshare removes it`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        let sam = try #require(AclScope("sam@example.com"))

        try await harness.moneta.send(.calendar(.share(created.id, sam, role: .reader)))
        #expect(try await harness.rules(of: created.id).contains(AclRule(scope: sam, role: .reader)))

        try await harness.moneta.send(.calendar(.share(created.id, sam, role: .writer)))
        let changed = try await harness.rules(of: created.id).filter { $0.scope == sam }
        #expect(changed == [AclRule(scope: sam, role: .writer)])

        try await harness.moneta.send(.calendar(.unshare(created.id, sam)))
        #expect(try await harness.rules(of: created.id).filter { $0.scope == sam }.isEmpty)
    }

    @Test func `the public and a domain get the scopes Google allows, and only owners share`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        let domain = try #require(AclScope("domain:example.com"))

        try await harness.moneta.send(.calendar(.share(created.id, .default, role: .freeBusyReader)))
        try await harness.moneta.send(.calendar(.share(created.id, domain, role: .reader)))

        let rules = try await harness.rules(of: created.id)
        #expect(rules.contains(AclRule(scope: .default, role: .freeBusyReader)))
        #expect(rules.contains(AclRule(scope: domain, role: .reader)))
        await #expect(throws: MonetaError.roleNotAllowed(.default, .writer)) {
            try await harness.moneta.send(.calendar(.share(created.id, .default, role: .writer)))
        }
        await #expect(throws: MonetaError.calendarNeedsOwner(Harness.team.id)) {
            try await harness.moneta.send(.calendar(.share(Harness.team.id, domain, role: .reader)))
        }
    }

    @Test func `transferring a calendar makes the new user its owner and leaves the old owner a writer`() async throws {
        let harness = try await Harness()
        let created = try await harness.createCalendar("Side project")
        let sam = try #require(EmailAddress("sam@example.com"))

        try await harness.moneta.send(.calendar(.transfer(created.id, to: sam)))

        #expect(try await harness.rules(of: created.id).contains(AclRule(scope: .user(sam), role: .owner)))
        #expect(try await harness.calendar(created.id.remote)?.access == .writer)
        await #expect(throws: MonetaError.primaryCalendarIsFixed(Harness.primary)) {
            try await harness.moneta.send(.calendar(.transfer(Harness.primary, to: sam)))
        }
        await #expect(throws: MonetaError.calendarNeedsOwner(created.id)) {
            try await harness.moneta.send(.calendar(.transfer(created.id, to: sam)))
        }
    }

    @Test func `a pull picks up a calendar that another device created or deleted`() async throws {
        let harness = try await Harness()
        let draft = CalendarDraft(name: "Elsewhere", timeZone: Harness.zurich)
        _ = try await harness.fake.perform(.calendar(.create(draft)))
        #expect(try await harness.calendars().map(\.name) == ["Primary", "Team"])

        try await harness.moneta.syncNow()
        #expect(try await harness.calendars().map(\.name).sorted() == ["Elsewhere", "Primary", "Team"])

        let elsewhere = try #require(try await harness.calendars().first { $0.name == "Elsewhere" })
        _ = try await harness.fake.perform(.calendar(.delete(elsewhere.id)))
        try await harness.moneta.syncNow()
        #expect(try await harness.calendars().map(\.name).sorted() == ["Primary", "Team"])
    }
}
