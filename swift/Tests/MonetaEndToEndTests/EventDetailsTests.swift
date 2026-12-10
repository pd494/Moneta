import Foundation
import Testing

@testable import Moneta

extension EventsTests {
    func attendees(_ id: String) async throws -> [Object] {
        try await google.event(id)["attendees"] as? [Object] ?? []
    }

    func attendee(_ id: String, _ email: String) async throws -> Object? {
        try await attendees(id).first { $0["email"] as? String == email }
    }

    func emails(_ id: String) async throws -> [String] {
        try await attendees(id).compactMap { $0["email"] as? String }.sorted()
    }

    func attachmentURLs(_ id: String) async throws -> [String] {
        try await (google.event(id)["attachments"] as? [Object] ?? []).compactMap { $0["fileUrl"] as? String }.sorted()
    }

    func series(_ made: Made, _ title: String, guests: [String] = [], meet: Bool? = false) async throws -> (master: String, instances: [String]) {
        let event = try await google.create(
            made, title, start: at("2034-05-02 09:00", la),
            edit {
                $0.startZone = TimeZone(identifier: la)
                $0.recurrence = ["RRULE:FREQ=WEEKLY;COUNT=3"]
                $0.guests = guests
                $0.meet = meet
            })
        let instances = try await google.items(google.eventPath(event.id) + "/instances").compactMap { $0["id"] as? String }
        try #require(instances.count == 3)
        return (event.id, instances)
    }

    @Test func guestsAreAddedOnceInAnyCaseAndRemovedLeavingOthersAlone() async throws {
        try await google.scoped { made in
            let event = try await google.create(
                made, "Moneta e2e guests", start: at("2034-03-01 10:00", la),
                edit {
                    $0.guests = ["Alice@Example.com"]
                    $0.meet = false
                    $0.optionalGuests = ["bob@example.com"]
                    $0.guestsCanInviteOthers = false
                    $0.guestsCanSeeOtherGuests = false
                })
            let stored = try await google.event(event.id)
            #expect(try await emails(event.id) == ["alice@example.com", "bob@example.com"])
            #expect(try await attendee(event.id, "alice@example.com")?["responseStatus"] as? String == "needsAction")
            #expect(try await attendee(event.id, "alice@example.com")?["optional"] == nil)
            #expect(try await attendee(event.id, "bob@example.com")?["optional"] as? Bool == true)
            #expect(stored["guestsCanModify"] == nil)
            #expect(stored["guestsCanInviteOthers"] as? Bool == false)
            #expect(stored["guestsCanSeeOtherGuests"] as? Bool == false)

            _ = try await change(event.id, edit { $0.guestsCanModify = true })
            #expect(try await google.event(event.id)["guestsCanModify"] as? Bool == true)

            _ = try await change(event.id, edit { $0.guests = ["alice@example.com", "ALICE@EXAMPLE.COM"]; $0.optionalGuests = ["Bob@example.com"] })
            #expect(try await emails(event.id) == ["alice@example.com", "bob@example.com"])
            #expect(try await attendee(event.id, "bob@example.com")?["optional"] as? Bool == true)

            _ = try await change(event.id, edit { $0.guests = ["bob@example.com"] })
            #expect(try await attendee(event.id, "bob@example.com")?["optional"] as? Bool != true)

            let before = try await google.stable(event.id)
            _ = try await change(event.id, edit { $0.removeGuests = ["nobody@example.com"] })
            #expect(try await changes(event.id, since: before) == [])

            _ = try await change(event.id, edit { $0.removeGuests = ["ALICE@Example.com"] })
            #expect(try await emails(event.id) == ["bob@example.com"])
            _ = try await change(event.id, edit { $0.removeGuests = ["bob@example.com"] })
            #expect(try await google.event(event.id)["attendees"] == nil)
        }
    }

    @Test func yourOwnAddressAsAGuestIsStoredOnceAsAnInvitedGuest() async throws {
        try await google.scoped { made in
            let me = try #require(try await google.moneta.accounts().first { $0.kind == .google }?.email)
            let event = try await google.create(made, "Moneta e2e own guest", start: at("2034-03-02 10:00", la), edit { $0.guests = [me]; $0.meet = false })
            _ = try await change(event.id, edit { $0.guests = [me.uppercased()] })
            #expect(try await emails(event.id) == [me])
            #expect(try await attendee(event.id, me)?["responseStatus"] as? String == "needsAction")
            #expect(try await attendee(event.id, me)?["self"] == nil)
        }
    }

    @Test func rsvpChangesOnlyYourAnswerAndNeedsYouAsAGuest() async throws {
        try await google.scoped { made in
            let alone = try await google.create(made, "Moneta e2e alone", start: at("2034-03-03 10:00", la))
            await rejects(404) { try await google.moneta.respond(to: alone.id, in: testCalendar, .declined) }
            #expect(try await google.event(alone.id)["attendees"] == nil)

            let event = try await google.create(
                made, "Moneta e2e rsvp", start: at("2034-03-03 12:00", la), edit { $0.guests = [testCalendar, "alice@example.com"]; $0.meet = false })
            let mine = try await attendee(event.id, testCalendar)
            #expect(mine?["self"] as? Bool == true && mine?["organizer"] as? Bool == true)

            _ = try await google.moneta.respond(to: event.id, in: testCalendar, .declined, comment: "Out that day")
            #expect(try await attendee(event.id, testCalendar)?["responseStatus"] as? String == "declined")
            #expect(try await attendee(event.id, testCalendar)?["comment"] as? String == "Out that day")
            #expect(try await attendee(event.id, "alice@example.com")?["responseStatus"] as? String == "needsAction")

            _ = try await google.moneta.respond(to: event.id, in: testCalendar, .tentative)
            #expect(try await attendee(event.id, testCalendar)?["responseStatus"] as? String == "tentative")
            #expect(try await attendee(event.id, testCalendar)?["comment"] as? String == "Out that day")

            _ = try await google.moneta.respond(to: event.id, in: testCalendar, .tentative, comment: "")
            #expect(try await attendee(event.id, testCalendar)?["comment"] == nil)

            _ = try await google.moneta.respond(to: event.id, in: testCalendar, .accepted)
            #expect(try await attendee(event.id, testCalendar)?["responseStatus"] as? String == "accepted")
            #expect(try await emails(event.id) == [testCalendar, "alice@example.com"].sorted())
        }
    }

    @Test func rsvpOnOneInstanceLeavesTheSeriesAndTheOtherInstancesAlone() async throws {
        try await google.scoped { made in
            let (master, instances) = try await series(made, "Moneta e2e rsvp series", guests: [testCalendar, "alice@example.com"])
            _ = try await google.moneta.respond(to: instances[1], in: testCalendar, .declined)
            #expect(try await attendee(instances[1], testCalendar)?["responseStatus"] as? String == "declined")
            #expect(try await attendee(instances[0], testCalendar)?["responseStatus"] as? String != "declined")
            #expect(try await attendee(instances[2], testCalendar)?["responseStatus"] as? String != "declined")
            #expect(try await attendee(master, testCalendar)?["responseStatus"] as? String != "declined")

            _ = try await google.moneta.respond(to: master, in: testCalendar, .tentative)
            #expect(try await attendee(master, testCalendar)?["responseStatus"] as? String == "tentative")
            for instance in instances {
                #expect(try await attendee(instance, testCalendar)?["responseStatus"] as? String == "tentative")
            }
        }
    }

    @Test func meetIsCreatedOnceRemovedAndCreatedAgainWithANewLink() async throws {
        try await google.scoped { made in
            func conference(_ id: String) async throws -> (id: String, link: String)? {
                let stored = try await google.event(id)
                guard let link = stored["hangoutLink"] as? String else { return nil }
                let data = try #require(stored["conferenceData"] as? Object)
                let entries = try #require(data["entryPoints"] as? [Object])
                #expect(entries.contains { $0["entryPointType"] as? String == "video" && $0["uri"] as? String == link })
                #expect(value(data, "conferenceSolution", "key", "type") == "hangoutsMeet")
                return (try #require(data["conferenceId"] as? String), link)
            }

            let event = try await google.create(made, "Moneta e2e meet", start: at("2034-03-04 10:00", la), edit { $0.meet = true })
            let first = try #require(try await conference(event.id))
            #expect(first.link.hasPrefix("https://meet.google.com/"))

            let again = try await change(event.id, edit { $0.meet = true })
            #expect(again.hangoutLink == first.link)
            let second = try #require(try await conference(event.id))
            #expect(second.id == first.id)

            _ = try await change(event.id, edit { $0.title = "Moneta e2e meet renamed" })
            #expect(try await conference(event.id)?.link == first.link)

            _ = try await change(event.id, edit { $0.meet = false })
            #expect(try await google.event(event.id)["conferenceData"] == nil)
            #expect(try await google.event(event.id)["hangoutLink"] == nil)
            _ = try await change(event.id, edit { $0.meet = false })

            _ = try await change(event.id, edit { $0.meet = true })
            let third = try #require(try await conference(event.id))
            #expect(third.id != first.id && third.link != first.link)
        }
    }

    @Test func aFollowingSplitThatMovesTheTimeGetsANewMeetLinkAndOtherSplitsKeepIt() async throws {
        try await google.scoped { made in
            let (master, instances) = try await series(made, "Moneta e2e split meet", meet: true)
            let link = try #require(try await google.event(master)["hangoutLink"] as? String)

            let sameStart = try await google.moneta.event(instances[1], in: testCalendar).start.instant(in: .gmt)
            let renamed = try await google.moneta.editEvent(instances[1], in: testCalendar, scope: .following, edit {
                $0.title = "Moneta e2e split meet renamed"
                $0.start = sameStart
            })
            await made.add(renamed.id)
            #expect(renamed.id != master)
            #expect(try await google.event(renamed.id)["hangoutLink"] as? String == link)
            #expect(try await google.event(master)["hangoutLink"] as? String == link)

            let tail = try await google.items(google.eventPath(renamed.id) + "/instances").compactMap { $0["id"] as? String }
            let moved = try await google.moneta.editEvent(
                tail[1], in: testCalendar, scope: .following, edit { $0.start = at("2034-05-16 10:00", self.la) })
            await made.add(moved.id)
            let newLink = try #require(try await google.event(moved.id)["hangoutLink"] as? String)
            #expect(newLink.hasPrefix("https://meet.google.com/") && newLink != link)
            #expect(try await google.event(renamed.id)["hangoutLink"] as? String == link)
            #expect(try await google.event(master)["hangoutLink"] as? String == link)
            #expect(value(try await google.event(moved.id), "start", "dateTime") == "2034-05-16T10:00:00-07:00")
        }
    }

    @Test func aFollowingSplitOfASeriesWithGuestsKeepsItsMeetLink() async throws {
        try await google.scoped { made in
            let (master, instances) = try await series(made, "Moneta e2e split guests meet", guests: ["alice@example.com"], meet: true)
            let link = try #require(try await google.event(master)["hangoutLink"] as? String)
            let renamed = try await google.moneta.editEvent(instances[1], in: testCalendar, scope: .following, edit { $0.title = "Moneta e2e split guests renamed" })
            await made.add(renamed.id)
            #expect(renamed.id != master)
            let stored = try await google.event(renamed.id)
            #expect(stored["hangoutLink"] as? String == link)
            #expect(try await emails(renamed.id) == ["alice@example.com"])
            #expect(try await google.event(master)["hangoutLink"] as? String == link)
        }
    }

    @Test func anAllDayEventIsFreeByDefaultAndATimedEventStaysBusy() async throws {
        try await google.scoped { made in
            let day = at("2034-06-01 00:00", la)
            let free = try await google.create(made, "Moneta e2e all-day", start: day, edit { $0.allDay = true; $0.startZone = TimeZone(identifier: self.la) })
            #expect(value(try await google.event(free.id), "transparency") == "transparent")
            #expect(value(try await google.event(free.id), "start", "date") == "2034-06-01")

            let busy = try await google.create(
                made, "Moneta e2e all-day busy", start: day,
                edit { $0.allDay = true; $0.availability = .busy; $0.startZone = TimeZone(identifier: self.la) })
            #expect(value(try await google.event(busy.id), "transparency") ?? "opaque" == "opaque")

            let timed = try await google.create(made, "Moneta e2e timed busy", start: at("2034-06-01 10:00", la))
            #expect(value(try await google.event(timed.id), "transparency") ?? "opaque" == "opaque")
        }
    }

    @Test func rsvpOnACancelledInstanceFailsWithGoneAndChangesNothing() async throws {
        try await google.scoped { made in
            let (_, instances) = try await series(made, "Moneta e2e cancelled rsvp", guests: [testCalendar, "alice@example.com"])
            try await google.moneta.deleteEvent(instances[1], in: testCalendar)
            #expect(try await google.event(instances[1])["status"] as? String == "cancelled")
            await rejects(410) { try await google.moneta.respond(to: instances[1], in: testCalendar, .declined) }
            await rejects(410) { try await change(instances[1], edit { $0.title = "Moneta e2e cancelled rsvp renamed" }) }
            #expect(try await google.event(instances[1])["status"] as? String == "cancelled")
            #expect(try await attendee(instances[0], testCalendar)?["responseStatus"] as? String != "declined")
        }
    }

    @Test func meetLinkIsTheStoredLinkOrFailsWithNotFound() async throws {
        try await google.scoped { made in
            let event = try await google.create(made, "Moneta e2e link", start: at("2034-03-09 10:00", la))
            await rejects(404) { try await google.moneta.meetLink(of: event.id, in: testCalendar) }
            _ = try await change(event.id, edit { $0.meet = true })
            let link = try #require(try await google.event(event.id)["hangoutLink"] as? String)
            #expect(try await google.moneta.meetLink(of: event.id, in: testCalendar) == link)
        }
    }

    @Test func attachmentsAreAddedOnceKeptAcrossEditsAndRemoved() async throws {
        try await google.scoped { made in
            let one = "https://drive.google.com/open?id=moneta-e2e-file-one"
            let two = "https://drive.google.com/open?id=moneta-e2e-file-two"
            let event = try await google.create(made, "Moneta e2e files", start: at("2034-03-05 10:00", la), edit { $0.attachments = [one] })
            #expect(try await attachmentURLs(event.id) == [one])

            _ = try await change(event.id, edit { $0.attachments = [one, two] })
            #expect(try await attachmentURLs(event.id) == [one, two])

            _ = try await change(event.id, edit { $0.title = "Moneta e2e files renamed"; $0.location = "Room 9" })
            #expect(try await attachmentURLs(event.id) == [one, two])

            _ = try await change(event.id, edit { $0.removeAttachments = [one, "https://drive.google.com/open?id=never-added"] })
            #expect(try await attachmentURLs(event.id) == [two])
            _ = try await change(event.id, edit { $0.removeAttachments = [two] })
            #expect(try await google.event(event.id)["attachments"] == nil)
        }
    }

    @Test func remindersAreSetResetAndCappedByGoogle() async throws {
        try await google.scoped { made in
            func reminders(_ id: String) async throws -> (useDefault: Bool?, overrides: [String]) {
                let stored = try await google.event(id)["reminders"] as? Object
                let overrides = (stored?["overrides"] as? [Object] ?? []).map { "\($0["method"] as? String ?? ""):\($0["minutes"] as? Int ?? -1)" }.sorted()
                return (stored?["useDefault"] as? Bool, overrides)
            }
            func popups(_ minutes: [Int]) -> Event.Reminders {
                Event.Reminders(useDefault: false, overrides: minutes.map { Reminder(argument: "popup:\($0)")! })
            }

            let event = try await google.create(
                made, "Moneta e2e reminders", start: at("2034-03-06 10:00", la),
                edit { $0.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:10")!, Reminder(argument: "email:60")!]) })
            let set = try await reminders(event.id)
            #expect(set.useDefault == false && set.overrides == ["email:60", "popup:10"])

            _ = try await change(event.id, edit { $0.reminders = Event.Reminders(useDefault: true) })
            let standard = try await reminders(event.id)
            #expect(standard.useDefault == true && standard.overrides == [])

            _ = try await change(event.id, edit { $0.reminders = Event.Reminders(useDefault: false, overrides: []) })
            let none = try await reminders(event.id)
            #expect(none.useDefault == false && none.overrides == [])

            _ = try await change(event.id, edit { $0.reminders = popups([1, 2, 3, 4, 5]) })
            #expect(try await reminders(event.id).overrides.count == 5)
            let before = try await google.stable(event.id)
            await rejects(400, "eventRemindersCountExceedsLimit") { try await change(event.id, edit { $0.reminders = popups([1, 2, 3, 4, 5, 6]) }) }
            #expect(try await changes(event.id, since: before) == [])

            _ = try await change(event.id, edit { $0.reminders = popups([40321]) })
            #expect(try await reminders(event.id).overrides == ["popup:40320"])
        }
    }

    @Test func colorVisibilityAndAvailabilityAreStoredAndCleared() async throws {
        try await google.scoped { made in
            let event = try await google.create(
                made, "Moneta e2e look", start: at("2034-03-07 10:00", la),
                edit { $0.colorId = "5"; $0.visibility = .private; $0.availability = .free })
            let stored = try await google.event(event.id)
            #expect(value(stored, "colorId") == "5" && value(stored, "visibility") == "private" && value(stored, "transparency") == "transparent")

            _ = try await change(event.id, edit { $0.visibility = .confidential; $0.availability = .busy; $0.colorId = "11" })
            let again = try await google.event(event.id)
            #expect(value(again, "colorId") == "11" && value(again, "visibility") == "confidential")
            #expect(value(again, "transparency") ?? "opaque" == "opaque")

            _ = try await change(event.id, edit { $0.visibility = .public; $0.colorId = "" })
            let cleared = try await google.event(event.id)
            #expect(value(cleared, "visibility") == "public" && cleared["colorId"] == nil)

            let before = try await google.stable(event.id)
            await rejects(400, "invalid") { try await change(event.id, edit { $0.colorId = "12" }) }
            #expect(try await changes(event.id, since: before) == [])
        }
    }

    @Test func colorOnOneInstanceLeavesTheSeriesAlone() async throws {
        try await google.scoped { made in
            let (master, instances) = try await series(made, "Moneta e2e color series")
            _ = try await change(instances[1], edit { $0.colorId = "9" })
            #expect(value(try await google.event(instances[1]), "colorId") == "9")
            #expect(try await google.event(instances[0])["colorId"] == nil)
            #expect(try await google.event(instances[2])["colorId"] == nil)
            #expect(try await google.event(master)["colorId"] == nil)
        }
    }

    @Test func eventTypesAreRefusedOnThisAccountAndNeverLeaveAnEvent() async throws {
        let refusals: [(Event.Kind, String, String)] = [
            (.focusTime, "malformedFocusTimeEvent", testCalendar),
            (.outOfOffice, "malformedOutOfOfficeEvent", testCalendar),
            (.workingLocation, "malformedWorkingLocationEvent", testCalendar),
        ]
        for (kind, reason, calendar) in refusals {
            await rejects(400, reason) {
                let event = try await google.moneta.createEvent(
                    in: calendar,
                    edit {
                        $0.title = "Moneta e2e \(kind.rawValue)"
                        $0.start = at("2034-04-01 10:00", la)
                        $0.kind = kind
                        $0.autoDecline = kind == .workingLocation ? nil : .declineOnlyNewConflictingInvitations
                        $0.workingLocation = kind == .workingLocation ? .homeOffice : nil
                        $0.availability = kind == .workingLocation ? .free : nil
                        $0.visibility = kind == .workingLocation ? .public : nil
                    })
                _ = try? await google.call("DELETE", google.eventPath(event.id, in: calendar) + "?sendUpdates=none")
                return event
            }
        }
        let leftover = try await google.items("calendars/primary/events?q=Moneta%20e2e&timeMin=2034-01-01T00:00:00Z&timeMax=2035-01-01T00:00:00Z")
        #expect(leftover.isEmpty)
    }
}
