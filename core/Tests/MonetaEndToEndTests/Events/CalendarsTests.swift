import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct CalendarsTests {
    let google: Google

    init() async throws {
        google = try await Google()
    }

    func calendar(_ id: String) async throws -> Object {
        try await google.get("calendars/\(segment(id))")
    }

    func listEntry(_ id: String) async throws -> Object {
        try await google.get("users/me/calendarList/\(segment(id))")
    }

    func rules(_ id: String) async throws -> [String: String] {
        try await Dictionary(uniqueKeysWithValues: google.items("calendars/\(segment(id))/acl").map { ("\($0["id"] ?? "")", "\($0["role"] ?? "")") })
    }

    func restore(_ original: CalendarListEntry) async throws -> CalendarListEntry {
        try await google.moneta.calendars.edit(
            original.id, description: original.description ?? "", colorID: original.colorId, reminders: original.defaultReminders ?? [],
            notifications: (original.notificationSettings?.notifications ?? []).map(\.type))
    }

    func listedIDs() async throws -> [String] {
        try await google.items("users/me/calendarList?showHidden=true&maxResults=250").compactMap { $0["id"] as? String }.sorted()
    }

    @Test func listMatchesGoogle() async throws {
        #expect(try await google.moneta.calendars.list().map(\.id).sorted() == (try await listedIDs()))
    }

    @Test func aCalendarLivesThroughCreateEditAndDelete() async throws {
        let id = try await google.moneta.calendars.create(name: "Moneta e2e", description: "描述 🌍\nsecond line", timeZone: "America/Los_Angeles").id
        do {
            let created = try await calendar(id)
            #expect(created["description"] as? String == "描述 🌍\nsecond line")
            #expect(created["timeZone"] as? String == "America/Los_Angeles")

            _ = try await google.moneta.calendars.edit(id, name: "Moneta e2e 日本語", timeZone: "Asia/Kolkata", hidden: true)
            let renamed = try await calendar(id)
            #expect(renamed["summary"] as? String == "Moneta e2e 日本語")
            #expect(renamed["timeZone"] as? String == "Asia/Kolkata")
            #expect(try await listEntry(id)["hidden"] as? Bool == true)

            try await google.moneta.calendars.delete(id)
        } catch {
            try? await google.moneta.calendars.delete(id)
            throw error
        }
        #expect(!(try await listedIDs()).contains(id))
    }

    @Test func sharingAddsChangesAndRemovesRulesOnTheTestCalendar() async throws {
        let id = testCalendar
        let person = AclRule.Scope(type: .user, value: "moneta-e2e-reader@example.com")
        let everyone = AclRule.Scope(type: .default, value: nil)
        let start = try await rules(id)
        do {
            _ = try await google.moneta.calendars.share(id, with: person, as: .reader)
            #expect(try await rules(id)[person.ruleID] == "reader")
            _ = try await google.moneta.calendars.share(id, with: person, as: .writer)
            _ = try await google.moneta.calendars.share(id, with: everyone, as: .freeBusyReader)
            let shared = try await rules(id)
            #expect(shared[person.ruleID] == "writer" && shared["default"] == "freeBusyReader" && shared.count == start.count + 2)

            let listed = try await Dictionary(uniqueKeysWithValues: google.moneta.calendars.sharing(id).map { ($0.id, $0.role.rawValue) })
            #expect(listed == shared)

            try await google.moneta.calendars.unshare(id, from: person)
            try await google.moneta.calendars.unshare(id, from: everyone)
        } catch {
            try? await google.moneta.calendars.unshare(id, from: person)
            try? await google.moneta.calendars.unshare(id, from: everyone)
            throw error
        }
        #expect(try await rules(id) == start)
    }

    @Test func editReturnsWhatGoogleStoredOnTheTestCalendar() async throws {
        let id = testCalendar
        let original = try await google.moneta.calendars.calendar(id)
        let reminders = try ["popup:10", "email:30"].map { try #require(Reminder(argument: $0)) }
        do {
            let edited = try await google.moneta.calendars.edit(
                id, description: "Moneta e2e", backgroundColor: "#123456", foregroundColor: "#ffffff", reminders: reminders,
                notifications: [.eventCreation, .agenda])
            let stored = try await listEntry(id)
            #expect(try await calendar(id)["description"] as? String == edited.description)
            #expect(stored["backgroundColor"] as? String == "#123456" && edited.backgroundColor == "#123456")
            #expect(stored["foregroundColor"] as? String == "#ffffff" && edited.foregroundColor == "#ffffff")
            let storedReminders = (stored["defaultReminders"] as? [Object] ?? []).map { "\($0["method"] ?? ""):\($0["minutes"] ?? "")" }
            #expect(Set(storedReminders) == ["popup:10", "email:30"])
            #expect(Set((edited.defaultReminders ?? []).map { "\($0.method):\($0.minutes)" }) == ["popup:10", "email:30"])
            let storedKinds = ((stored["notificationSettings"] as? Object)?["notifications"] as? [Object] ?? []).map { "\($0["type"] ?? "")/\($0["method"] ?? "")" }
            #expect(Set(storedKinds) == ["eventCreation/email", "agenda/email"])

            let kept = try await google.moneta.calendars.edit(id, timeZone: "Etc/GMT+12", colorID: "0")
            let storedZone = try await calendar(id)["timeZone"] as? String
            #expect(kept.timeZone == original.timeZone && kept.timeZone == storedZone)
        } catch {
            _ = try await restore(original)
            throw error
        }
        let restored = try await restore(original)
        #expect(try JSON(restored) == JSON(original))
    }

    @Test func renamingACalendarYouOwnDropsItsOverride() async throws {
        let id = testCalendar
        let entry = "users/me/calendarList/\(segment(id))"
        let name = try #require(try await calendar(id)["summary"] as? String)
        #expect(try await google.call("PATCH", entry, body: #"{"summaryOverride":"Moneta e2e override"}"#).status == 200)
        do {
            let renamed = try await google.moneta.calendars.edit(id, name: name)
            #expect(try await listEntry(id)["summaryOverride"] == nil)
            #expect(renamed.summaryOverride == nil)
            #expect(try await calendar(id)["summary"] as? String == name)
        } catch {
            #expect(try await google.call("PATCH", entry, body: #"{"summaryOverride":null}"#).status == 200)
            throw error
        }
    }

    @Test func aSubscribedCalendarTakesANameOfItsOwn() async throws {
        let listed = try await listedIDs()
        let candidates = ["indian", "uk", "canadian", "australian", "german"].map { "en.\($0)#holiday@group.v.calendar.google.com" }
        let id = try #require(candidates.first { !listed.contains($0) })
        _ = try await google.moneta.calendars.subscribe(id)
        do {
            let title = try await calendar(id)["summary"] as? String
            let renamed = try await google.moneta.calendars.edit(id, name: "Moneta e2e renamed")
            #expect(try await listEntry(id)["summaryOverride"] as? String == "Moneta e2e renamed")
            #expect(renamed.summaryOverride == "Moneta e2e renamed")
            #expect(try await calendar(id)["summary"] as? String == title)
            try await google.moneta.calendars.unsubscribe(id)
        } catch {
            try? await google.moneta.calendars.unsubscribe(id)
            throw error
        }
        #expect(try await listedIDs() == listed)
    }

    @Test func colorsMatchGoogle() async throws {
        var expected = try await google.get("colors")
        expected = ["calendar": expected["calendar"]!, "event": expected["event"]!]
        #expect(try JSON(try await google.moneta.calendars.colors()) == JSONDecoder().decode(JSON.self, from: JSONSerialization.data(withJSONObject: expected)))
    }

    @Test func settingsMatchGoogle() async throws {
        let ours = try await Dictionary(uniqueKeysWithValues: google.moneta.calendars.settings().map { ($0.id, $0.value) })
        let theirs = try await Dictionary(uniqueKeysWithValues: google.items("users/me/settings").map { ("\($0["id"] ?? "")", "\($0["value"] ?? "")") })
        #expect(!ours.isEmpty && ours == theirs)
    }
}
