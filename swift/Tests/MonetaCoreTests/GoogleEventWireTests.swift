import Foundation
@testable import MonetaCore
import Testing

struct GoogleEventWireTests {
    typealias Fixture = GoogleFixture

    static let ana = EmailAddress("ana@example.com")!
    static let bo = EmailAddress("bo@example.com")!
    static let singleEvents = [
        "event-timed", "event-all-day", "event-attendees", "event-meet", "event-focus-time", "event-out-of-office",
        "event-working-location",
    ]

    @Test func `a timed event decodes every field`() throws {
        var permissions = GuestPermissions()
        permissions.canModify = true
        permissions.canInviteOthers = false
        let expected = Event(
            id: EventID("0g4q8ojp5u1n0b9c2d3e4f5g6h")!,
            calendar: Fixture.calendar,
            title: "Design review",
            time: Fixture.timed("2026-12-10T08:00:00Z", "2026-12-10T09:30:00Z"),
            location: "Room 4B",
            notes: "Bring <b>slides</b>",
            organizer: Person(email: EmailAddress("ada@example.com")!),
            guestPermissions: permissions,
            reminders: .custom(try ReminderSet([Reminder(.popup, minutesBefore: 10), Reminder(.email, minutesBefore: 1440)])),
            appearance: .palette(ColorKey("11")),
            visibility: .private,
            availability: .free,
            attachments: try AttachmentList([Attachment(
                url: URL(string: "https://drive.google.com/open?id=1abc")!, title: "Slides",
                mimeType: "application/vnd.google-apps.presentation"
            )]),
            todo: TodoLink(todo: TodoID("t01JF")!, occurrence: CivilDate("2026-12-10"))
        )

        #expect(try Fixture.event("event-timed") == expected)
    }

    @Test func `an all-day event keeps its civil days and an exclusive end`() throws {
        let event = try Fixture.event("event-all-day")

        #expect(event.time == .allDay(try DayRange(first: CivilDate("2026-12-24")!, endExclusive: CivilDate("2026-12-27")!)))
        #expect(event.status == .tentative)
        #expect(event.reminders == .calendarDefault)
        #expect(event.availability == .free)
    }

    @Test func `an invitation decodes the guests, the self attendee and a label`() throws {
        let event = try Fixture.event("event-attendees")

        #expect(GoogleEventIdentity.remoteID(event.id) == "_60q30c1g60o30e1i60o4ac1g60rj8gpl88rj2c1h84s34h9g60s30c1g60o30c1g")
        #expect(event.organizer == Person(email: EmailAddress("sam@example.com")!, name: "Sam"))
        #expect(event.attendees == [
            Attendee(email: EmailAddress("sam@example.com")!, name: "Sam", response: Response(.accepted), isOrganizer: true),
            Attendee(email: EmailAddress("ada@example.com")!, isSelf: true),
            Attendee(email: Self.bo, response: Response(.tentative, note: "Might be late"), isOptional: true, additionalGuests: 1),
            Attendee(
                email: EmailAddress("c_1888abc@resource.calendar.google.com")!, name: "Room 4B", response: Response(.accepted),
                isResource: true
            ),
        ])
        #expect(event.selfAttendee?.email == EmailAddress("ada@example.com"))
        #expect(!event.guestPermissions.canSeeGuestList)
        #expect(event.appearance == .label(LabelID("4a9e0b55-8c3e-4d0f-9a8e-1f2b3c4d5e6f")!))
    }

    @Test func `a Meet conference decodes its join link, dial-in and notes`() throws {
        let meet = URL(string: "https://meet.google.com/abc-defg-hij")!

        #expect(try Fixture.event("event-meet").conference == .ready(.googleMeet, join: meet, entryPoints: [
            EntryPoint(kind: .video, uri: meet, label: "meet.google.com/abc-defg-hij"),
            EntryPoint(kind: .phone, uri: URL(string: "tel:+1-555-010-0100")!, label: "+1 555-010-0100", pin: "123456789"),
            EntryPoint(kind: .more, uri: URL(string: "https://tel.meet/abc-defg-hij?pin=123456789")!, pin: "123456789"),
        ], notes: "Join a minute early"))
    }

    @Test func `special event types decode their properties`() throws {
        let focus = try Fixture.event("event-focus-time")
        let away = try Fixture.event("event-out-of-office")
        let office = try Fixture.event("event-working-location")

        #expect(focus.kind == .focusTime(FocusTime(doNotDisturb: true, autoDecline: .newConflicts, declineMessage: "Heads down until 11")))
        #expect(focus.visibility == .public && focus.availability == .busy)
        #expect(away.kind == .outOfOffice(OutOfOffice(autoDecline: .allConflicts, declineMessage: "On leave until the 24th")))
        #expect(away.time == Fixture.timed("2026-12-20T23:00:00Z", "2026-12-23T23:00:00Z"))
        #expect(office.kind == .workingLocation(.office(
            label: "Zurich office", buildingID: "ZRH-1", floorID: "4", floorSectionID: nil, deskID: "4B-12"
        )))
        #expect(office.reminders == .custom(try ReminderSet([])))
    }

    @Test func `a page yields the series, its exception, a cancelled occurrence and a removal`() throws {
        let page = try GoogleEventPage(json: Fixture.data("events-recurring-page"), in: Fixture.calendar)
        let series = EventID("7qhq3pf6gvf1fiv1lcp2grrpcg")!

        #expect(page.next == .cursor(SyncCursor(rawValue: "CPDAlvWDx70CEPDAlvWDx70CGAU=")))
        try #require(page.changes.count == 4)
        guard case .upsert(let master, let masterRemote) = page.changes[0], case .series(let recurrence) = master.role,
              case .upsert(let exception, let exceptionRemote) = page.changes[1] else {
            Issue.record("expected a series and an exception, got \(page.changes)")
            return
        }
        #expect(master.id == series && masterRemote == "7qhq3pf6gvf1fiv1lcp2grrpcg")
        #expect(recurrence.rule?.frequency == .weekly)
        #expect(recurrence.exclusions == [.instant(Fixture.instant("2026-12-25T08:00:00Z"))])
        #expect(exception.role == .exception(of: series, originalStart: .instant(Fixture.instant("2026-12-09T08:00:00Z"))))
        #expect(exception.time == Fixture.timed("2026-12-09T09:00:00Z", "2026-12-09T09:15:00Z"))
        #expect(exceptionRemote == "7qhq3pf6gvf1fiv1lcp2grrpcg_20261209T080000Z")
        #expect(exception.id == series)
        #expect(GoogleEventIdentity.remoteID(exception.occurrenceID) == exceptionRemote)
        #expect(page.changes[2] == .cancelledOccurrence(OccurrenceKey(
            series: series, originalStart: .instant(Fixture.instant("2026-12-11T08:00:00Z"))
        )))
        #expect(page.changes[3] == .removal(EventID("a1b2c3d4e5")!))
    }

    @Test(arguments: singleEvents)
    func `an insert body decodes back to the same event`(name: String) throws {
        var event = try Fixture.event(name)
        event.organizer = nil

        #expect(try Fixture.event(json: GoogleEventWrite.insert(event).body) == event)
    }

    @Test func `an insert body carries the client id, guests, a Meet request and the todo link`() throws {
        let id = EventID("0kfa3r2s9u0000000000000000")!
        let event = Event(
            id: id,
            calendar: Fixture.calendar,
            title: "Planning",
            time: Fixture.timed("2026-12-10T08:00:00Z", "2026-12-10T08:45:00Z"),
            location: "Room 4B",
            notes: "Agenda in the doc",
            attendees: [Attendee(email: Self.ana), Attendee(email: Self.bo, isOptional: true)],
            reminders: .custom(try ReminderSet([Reminder(.popup, minutesBefore: 10)])),
            conference: .requested(.googleMeet),
            appearance: .palette(ColorKey("5")),
            visibility: .private,
            attachments: try AttachmentList([Attachment(url: URL(string: "https://drive.google.com/open?id=1abc")!, title: "Agenda")]),
            todo: TodoLink(todo: TodoID("t01JF")!)
        )

        let write = GoogleEventWrite.insert(event)

        #expect(try Fixture.object(write.body) == Fixture.object(Fixture.data("insert-planning")))
        #expect(write.query.map(\.name) == ["conferenceDataVersion", "supportsAttachments"])
    }

    @Test func `a working location insert uses the home office shape`() throws {
        let event = Event(
            id: EventID("0kfa3r2s9u0000000000000001")!, calendar: Fixture.calendar, title: "Home",
            time: .allDay(DayRange(day: CivilDate("2026-12-17")!)), kind: .workingLocation(.home),
            visibility: .public, availability: .free
        )

        #expect(try Fixture.object(GoogleEventWrite.insert(event).body) == Fixture.object(Fixture.data("insert-working-location")))
    }

    struct PatchCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let edit: @Sendable (inout Event) -> Void
        let body: String
        let setsLabel: Bool
    }

    static let patches = [
        PatchCase(testDescription: "a title and a cleared location", edit: {
            $0.title = "New"
            $0.location = nil
        }, body: #"{"summary":"New","location":null}"#, setsLabel: false),
        PatchCase(testDescription: "a label", edit: { $0.appearance = .label(LabelID("l1")!) }, body: #"{"eventLabelId":"l1"}"#, setsLabel: true),
        PatchCase(testDescription: "a palette color", edit: { $0.appearance = .palette(ColorKey("11")) }, body: #"{"colorId":"11"}"#, setsLabel: false),
        PatchCase(testDescription: "the calendar color", edit: { $0.appearance = .calendarDefault }, body: #"{"colorId":null}"#, setsLabel: false),
        PatchCase(testDescription: "a cleared todo link", edit: { $0.todo = nil }, body: """
            {"extendedProperties":{"private":{"monetaTodoId":null,"monetaTodoOccurrence":null}}}
            """, setsLabel: false),
        PatchCase(testDescription: "a guest list", edit: { $0.attendees = [Attendee(email: ana)] }, body: """
            {"attendees":[{"email":"ana@example.com","responseStatus":"needsAction"}]}
            """, setsLabel: false),
        PatchCase(testDescription: "a removed conference", edit: { $0.conference = nil }, body: #"{"conferenceData":null}"#, setsLabel: false),
        PatchCase(testDescription: "a new time", edit: { $0.time = GoogleFixture.timed("2026-12-11T08:00:00Z", "2026-12-11T09:00:00Z") }, body: """
            {"start":{"dateTime":"2026-12-11T08:00:00Z","timeZone":"Europe/Zurich"},
             "end":{"dateTime":"2026-12-11T09:00:00Z","timeZone":"Europe/Zurich"}}
            """, setsLabel: false),
        PatchCase(testDescription: "a repeat rule", edit: {
            $0.role = .series(try! RFC5545.parse(["RRULE:FREQ=DAILY;COUNT=3"], start: $0.time))
        }, body: #"{"recurrence":["RRULE:FREQ=DAILY;COUNT=3"]}"#, setsLabel: false),
    ]

    @Test(arguments: patches)
    func `a patch sends only the touched fields and nulls the cleared ones`(patch: PatchCase) throws {
        let before = Event(
            id: EventID("0kfa3r2s9u0000000000000000")!, calendar: Fixture.calendar, title: "Planning",
            time: Fixture.timed("2026-12-10T08:00:00Z", "2026-12-10T08:45:00Z"), location: "Room 4B",
            conference: .requested(.googleMeet), appearance: .palette(ColorKey("5")), todo: TodoLink(todo: TodoID("t01JF")!)
        )
        var after = before
        patch.edit(&after)

        let write = GoogleEventWrite.patch(EventPatch(from: before, to: after))

        #expect(try Fixture.object(write.body) == Fixture.object(patch.body))
        #expect(write.query.contains(URLQueryItem(name: "eventLabelVersion", value: "1")) == patch.setsLabel)
    }

    @Test(arguments: ["_60q30c1g60o30e1i60o4ac1g", "a1b2c3d4e5"])
    func `every Google id maps to an event id and back`(remote: String) throws {
        let id = try #require(GoogleEventIdentity.eventID(remote: remote))

        #expect(GoogleEventIdentity.remoteID(id) == remote)
        #expect(GoogleEventIdentity.remoteID(.instance(OccurrenceKey(series: id, originalStart: .day(CivilDate("2026-12-09")!))))
            == remote + "_20261209")
    }
}

struct GoogleCalendarListWireTests {
    @Test func `the calendar list maps names, roles, colors and defaults`() throws {
        let page = try GoogleCalendarListPage(json: GoogleFixture.data("calendar-list"), account: GoogleFixture.account)
        let account = GoogleFixture.account

        #expect(page.nextPageToken == nil)
        #expect(page.calendars == [
            CalendarEntry(
                id: CalendarID(account: account, remote: "ada@example.com"), name: "ada@example.com", timeZone: GoogleFixture.zurich,
                access: .owner, isPrimary: true, color: CalendarColor("#9fe1e7"),
                defaultReminders: [try Reminder(.popup, minutesBefore: 10)], notifications: [.eventCreation, .agenda]
            ),
            CalendarEntry(
                id: CalendarID(account: account, remote: "team@group.calendar.google.com"), name: "Team (shared)",
                timeZone: TimeZone(identifier: "America/New_York")!, access: .writer, isPrimary: false, notes: "Team rota",
                location: "Zurich", color: CalendarColor("#16a765"), isHidden: true, isSelected: false
            ),
            CalendarEntry(
                id: CalendarID(account: account, remote: "en.swiss#holiday@group.v.calendar.google.com"),
                name: "Holidays in Switzerland", timeZone: GoogleFixture.zurich, access: .freeBusyReader, isPrimary: false
            ),
        ])
    }
}
