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
            #expect(try await attendee(event.id, "bob@example.com")?["optional"] as? Bool == true)
            #expect(stored["guestsCanInviteOthers"] as? Bool == false && stored["guestsCanSeeOtherGuests"] as? Bool == false)

            _ = try await change(event.id, edit { $0.guests = ["ALICE@EXAMPLE.COM", "bob@example.com"] })
            #expect(try await emails(event.id) == ["alice@example.com", "bob@example.com"])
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

    @Test func rsvpChangesOnlyYourAnswerAndNeedsYouAsAGuest() async throws {
        try await google.scoped { made in
            let alone = try await google.create(made, "Moneta e2e alone", start: at("2034-03-03 10:00", la))
            await rejects(404) { try await google.moneta.events.respond(to: alone.id, in: testCalendar, .declined) }
            #expect(try await google.event(alone.id)["attendees"] == nil)

            let event = try await google.create(
                made, "Moneta e2e rsvp", start: at("2034-03-03 12:00", la), edit { $0.guests = [testCalendar, "alice@example.com"]; $0.meet = false })
            let mine = try await attendee(event.id, testCalendar)
            #expect(mine?["self"] as? Bool == true && mine?["organizer"] as? Bool == true)

            _ = try await google.moneta.events.respond(to: event.id, in: testCalendar, .declined, comment: "Out that day")
            #expect(try await attendee(event.id, testCalendar)?["responseStatus"] as? String == "declined")
            #expect(try await attendee(event.id, testCalendar)?["comment"] as? String == "Out that day")
            #expect(try await attendee(event.id, "alice@example.com")?["responseStatus"] as? String == "needsAction")

            _ = try await google.moneta.events.respond(to: event.id, in: testCalendar, .accepted)
            #expect(try await attendee(event.id, testCalendar)?["responseStatus"] as? String == "accepted")
            #expect(try await emails(event.id) == [testCalendar, "alice@example.com"].sorted())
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
            #expect(try await google.moneta.events.meetLink(of: event.id, in: testCalendar) == first.link)

            _ = try await change(event.id, edit { $0.meet = true })
            #expect(try await conference(event.id)?.id == first.id)

            _ = try await change(event.id, edit { $0.meet = false })
            #expect(try await google.event(event.id)["conferenceData"] == nil)
            #expect(try await google.event(event.id)["hangoutLink"] == nil)
            await rejects(404) { try await google.moneta.events.meetLink(of: event.id, in: testCalendar) }

            _ = try await change(event.id, edit { $0.meet = true })
            let third = try #require(try await conference(event.id))
            #expect(third.id != first.id && third.link != first.link)
        }
    }

    @Test func aFollowingSplitOfASeriesWithGuestsKeepsItsMeetLink() async throws {
        try await google.scoped { made in
            let ids = try await weekly(made, "Moneta e2e split guests meet", start: "2034-05-02 09:00", guests: ["alice@example.com"], meet: true)
            let (master, instances) = (ids[0], Array(ids[1...]))
            let link = try #require(try await google.event(master)["hangoutLink"] as? String)
            let renamed = try await google.moneta.events.edit(instances[1], in: testCalendar, scope: .following, edit { $0.title = "Moneta e2e split guests renamed" })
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

            let timed = try await google.create(made, "Moneta e2e timed busy", start: at("2034-06-01 10:00", la))
            #expect(value(try await google.event(timed.id), "transparency") ?? "opaque" == "opaque")
        }
    }

    @Test func rsvpOnACancelledInstanceFailsWithGoneAndChangesNothing() async throws {
        try await google.scoped { made in
            let instances = Array(try await weekly(made, "Moneta e2e cancelled rsvp", start: "2034-05-02 09:00").dropFirst())
            try await google.moneta.events.delete(instances[1], in: testCalendar)
            #expect(try await google.event(instances[1])["status"] as? String == "cancelled")
            await rejects(410) { try await google.moneta.events.respond(to: instances[1], in: testCalendar, .declined) }
            await rejects(410) { try await change(instances[1], edit { $0.title = "Moneta e2e cancelled rsvp renamed" }) }
            #expect(try await google.event(instances[1])["status"] as? String == "cancelled")
            #expect(try await attendee(instances[0], testCalendar)?["responseStatus"] as? String != "declined")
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

            _ = try await change(event.id, edit { $0.removeAttachments = [one, "https://drive.google.com/open?id=never-added"] })
            #expect(try await attachmentURLs(event.id) == [two])
            _ = try await change(event.id, edit { $0.removeAttachments = [two] })
            #expect(try await google.event(event.id)["attachments"] == nil)
        }
    }

    @Test func remindersAreSetAndReset() async throws {
        try await google.scoped { made in
            func reminders(_ id: String) async throws -> (useDefault: Bool?, overrides: [String]) {
                let stored = try await google.event(id)["reminders"] as? Object
                let overrides = (stored?["overrides"] as? [Object] ?? []).map { "\($0["method"] as? String ?? ""):\($0["minutes"] as? Int ?? -1)" }.sorted()
                return (stored?["useDefault"] as? Bool, overrides)
            }
            let event = try await google.create(
                made, "Moneta e2e reminders", start: at("2034-03-06 10:00", la),
                edit { $0.reminders = Event.Reminders(useDefault: false, overrides: [Reminder(argument: "popup:10")!, Reminder(argument: "email:60")!]) })
            let set = try await reminders(event.id)
            #expect(set.useDefault == false && set.overrides == ["email:60", "popup:10"])

            _ = try await change(event.id, edit { $0.reminders = Event.Reminders(useDefault: true) })
            let standard = try await reminders(event.id)
            #expect(standard.useDefault == true && standard.overrides == [])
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
        }
    }
}
