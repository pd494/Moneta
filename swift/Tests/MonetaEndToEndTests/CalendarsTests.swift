import Foundation
import Testing

@testable import Moneta

@Suite(.enabled(if: hasSession), .serialized)
struct CalendarsTests {
    let google: Google
    let holidays = "en.usa#holiday@group.v.calendar.google.com"
    let reader = "moneta-e2e-reader@example.com"
    let holidayCandidates = ["indian", "uk", "canadian", "australian", "german"].map { "en.\($0)#holiday@group.v.calendar.google.com" }

    init() async throws {
        google = try await Google()
    }

    func calendar(_ id: String) async throws -> Object {
        try await google.get("calendars/\(google.moneta.segment(id))")
    }

    func listEntry(_ id: String) async throws -> Object {
        try await google.get("users/me/calendarList/\(google.moneta.segment(id))")
    }

    func rules(_ id: String) async throws -> [String: String] {
        var rules: [String: String] = [:]
        for item in try await google.items("calendars/\(google.moneta.segment(id))/acl") {
            if let rule = item["id"] as? String, let role = item["role"] as? String { rules[rule] = role }
        }
        return rules
    }

    func listedIDs() async throws -> [String] {
        var ids: [String] = []
        for item in try await google.items("users/me/calendarList?showHidden=true&maxResults=250") {
            if let id = item["id"] as? String { ids.append(id) }
        }
        return ids.sorted()
    }

    @Test func listMatchesGoogle() async throws {
        var ours: [String] = []
        for entry in try await google.moneta.calendars() { ours.append(entry.id) }
        #expect(ours.sorted() == (try await listedIDs()))
    }

    @Test func aCalendarLivesThroughCreateEditAndDelete() async throws {
        let prefix = "Moneta e2e "
        let longest = prefix + String(repeating: "x", count: 256 - prefix.count)
        let id = try await google.moneta.createCalendar(
            name: longest, description: "描述 🌍 עברית\nsecond line", timeZone: "America/Los_Angeles"
        ).id
        do {
            let created = try await calendar(id)
            #expect(created["summary"] as? String == longest)
            #expect(created["description"] as? String == "描述 🌍 עברית\nsecond line")
            #expect(created["timeZone"] as? String == "America/Los_Angeles")

            for timeZone in ["Asia/Kolkata", "Pacific/Kiritimati", "UTC", "America/Los_Angeles"] {
                _ = try await google.moneta.editCalendar(id, timeZone: timeZone)
                let stored = try await calendar(id)["timeZone"] as? String
                #expect(stored == timeZone)
                let shown = try await google.moneta.calendar(id).timeZone
                #expect(shown == timeZone)
            }
            await rejects(400) { try await google.moneta.editCalendar(id, timeZone: "Nowhere/Land") }
            let kept = try await calendar(id)["timeZone"] as? String
            #expect(kept == "America/Los_Angeles")

            let unicodeName = "Moneta e2e 日本語 émoji 🗓️ \(UUID().uuidString)"
            _ = try await google.moneta.editCalendar(id, name: unicodeName, description: "after", colorID: "5")
            let renamed = try await calendar(id)
            #expect(renamed["summary"] as? String == unicodeName)
            #expect(renamed["description"] as? String == "after")
            let color = try await listEntry(id)["colorId"] as? String
            #expect(color == "5")

            await rejects(400, "fieldValueExceedsLimit") { try await google.moneta.editCalendar(id, name: longest + "x") }
            let name = try await calendar(id)["summary"] as? String
            #expect(name == unicodeName)

            _ = try await google.moneta.editCalendar(id, description: "")
            let cleared = try await calendar(id)["description"]
            #expect(cleared == nil)

            _ = try await google.moneta.editCalendar(id, hidden: true)
            let hidden = try await listEntry(id)["hidden"] as? Bool
            #expect(hidden == true)
            _ = try await google.moneta.editCalendar(id, hidden: false)
            let shown = try await listEntry(id)["hidden"] as? Bool
            #expect(shown != true)

            try await google.moneta.deleteCalendar(id)
        } catch {
            try? await google.moneta.deleteCalendar(id)
            throw error
        }
        #expect(try await google.call("GET", "users/me/calendarList/\(google.moneta.segment(id))").status == 404)
        #expect(!(try await listedIDs()).contains(id))
    }

    @Test func createRejectsALongNameAnInvalidTimeZoneAndAnEmptyName() async throws {
        let tooLong = "Moneta e2e " + String(repeating: "x", count: 246)
        await rejects(400, "fieldValueExceedsLimit") { try await google.moneta.createCalendar(name: tooLong, description: nil, timeZone: nil) }
        let invalidZone = "Moneta e2e \(UUID().uuidString)"
        await rejects(400) { try await google.moneta.createCalendar(name: invalidZone, description: nil, timeZone: "Nowhere/Land") }
        await rejects(400, "required") { try await google.moneta.createCalendar(name: "", description: nil, timeZone: nil) }
        for entry in try await google.moneta.calendars() {
            #expect(entry.summary != tooLong && entry.summary != invalidZone && entry.summary != "")
        }
    }

    @Test func aCalendarYouOnlyReadCannotBeEdited() async throws {
        let before = try await calendar(holidays)["description"] as? String
        await rejects(403, "requiredAccessLevel") { try await google.moneta.editCalendar(holidays, description: "Moneta e2e changed") }
        #expect(try await calendar(holidays)["description"] as? String == before)
    }

    @Test func thePrimaryCalendarCannotBeDeletedOrUnsubscribed() async throws {
        let primary = try await google.get("calendars/primary")
        let email = try #require(primary["id"] as? String)
        for id in ["primary", email] {
            await rejects(403, "cannotDeletePrimaryCalendar") { try await google.moneta.deleteCalendar(id) }
            await rejects(403, "cannotChangeOwnPrimarySubscription") { try await google.moneta.unsubscribe(id) }
        }
        #expect(try await listedIDs().contains(email))
        #expect(try await listEntry("primary")["primary"] as? Bool == true)
    }

    @Test func sharingAddsChangesAndRemovesRulesOnTheTestCalendar() async throws {
        let id = testCalendar
        let email = try #require(try await google.get("calendars/primary")["id"] as? String)
        let person = AclRule.Scope(type: .user, value: reader)
        let everyone = AclRule.Scope(type: .default, value: nil)
        let start = try await rules(id)
        #expect(start["user:\(reader)"] == nil && start["default"] == nil)
        do {
            _ = try await google.moneta.share(id, with: person, as: .reader)
            #expect(try await rules(id)["user:\(reader)"] == "reader")

            _ = try await google.moneta.share(id, with: person, as: .reader)
            #expect(try await rules(id).count == start.count + 1)

            _ = try await google.moneta.share(id, with: person, as: .writer)
            #expect(try await rules(id)["user:\(reader)"] == "writer")
            #expect(try await rules(id).count == start.count + 1)

            let none = try await google.moneta.share(id, with: AclRule.Scope(argument: "moneta-e2e-none@example.com")!, as: .none)
            #expect(none.role == .none)
            #expect(try await rules(id)["user:moneta-e2e-none@example.com"] == nil)
            #expect(try await rules(id).count == start.count + 1)

            await rejects(400) { try await google.moneta.share(id, with: AclRule.Scope(argument: "default:x")!, as: .reader) }
            #expect(try await rules(id)["default"] == nil)

            _ = try await google.moneta.share(id, with: everyone, as: .freeBusyReader)
            #expect(try await rules(id)["default"] == "freeBusyReader")

            var listed: [String: String] = [:]
            for rule in try await google.moneta.sharing(id) { listed[rule.id] = rule.role.rawValue }
            #expect(listed == (try await rules(id)))

            await rejects(403, "cannotChangeOwnAcl") { try await google.moneta.share(id, with: AclRule.Scope(type: .user, value: email), as: .reader) }
            await rejects(403, "cannotChangeOwnAcl") { try await google.moneta.unshare(id, from: AclRule.Scope(type: .user, value: email)) }
            #expect(try await rules(id)["user:\(email)"] == "owner")

            try await google.moneta.unshare(id, from: person)
            #expect(try await rules(id)["user:\(reader)"] == nil)
            try await google.moneta.unshare(id, from: person)
            try await google.moneta.unshare(id, from: AclRule.Scope(type: .user, value: "nobody-e2e@example.com"))
            try await google.moneta.unshare(id, from: everyone)
        } catch {
            try? await google.moneta.unshare(id, from: person)
            try? await google.moneta.unshare(id, from: everyone)
            throw error
        }
        #expect(try await rules(id) == start)
    }

    @Test func aSubscribedCalendarTakesANameAColorsRemindersAndNotificationsOfItsOwn() async throws {
        let listed = try await listedIDs()
        let id = try #require(holidayCandidates.first { !listed.contains($0) })
        _ = try await google.moneta.subscribe(id)
        do {
            #expect(try await listEntry(id)["id"] as? String == id)
            let title = try await calendar(id)["summary"] as? String

            let renamed = try await google.moneta.editCalendar(id, name: "Moneta e2e renamed")
            #expect(try await listEntry(id)["summaryOverride"] as? String == "Moneta e2e renamed")
            #expect(try await calendar(id)["summary"] as? String == title)
            #expect(renamed.summaryOverride == "Moneta e2e renamed")
            _ = try await google.moneta.editCalendar(id, name: "")
            #expect((try await listEntry(id)["summaryOverride"] as? String ?? "").isEmpty)

            let reminders = try ["popup:10", "email:30"].map { try #require(Reminder(argument: $0)) }
            let edited = try await google.moneta.editCalendar(
                id, backgroundColor: "#123456", foregroundColor: "#ffffff", reminders: reminders, notifications: [.eventCreation, .agenda])
            let stored = try await listEntry(id)
            #expect(stored["backgroundColor"] as? String == "#123456")
            #expect(stored["foregroundColor"] as? String == "#ffffff")
            var storedReminders: Set<String> = []
            for item in stored["defaultReminders"] as? [Object] ?? [] {
                storedReminders.insert("\(item["method"] as? String ?? ""):\(item["minutes"] as? Int ?? 0)")
            }
            #expect(storedReminders == ["popup:10", "email:30"])
            var storedKinds: Set<String> = []
            for item in (stored["notificationSettings"] as? Object)?["notifications"] as? [Object] ?? [] {
                storedKinds.insert("\(item["type"] as? String ?? "")/\(item["method"] as? String ?? "")")
            }
            #expect(storedKinds == ["eventCreation/email", "agenda/email"])
            #expect(edited.backgroundColor == "#123456" && edited.foregroundColor == "#ffffff")
            #expect(Set((edited.defaultReminders ?? []).map { "\($0.method.rawValue):\($0.minutes)" }) == storedReminders)
            #expect(Set((edited.notificationSettings?.notifications ?? []).map(\.type.rawValue)) == ["eventCreation", "agenda"])

            _ = try await google.moneta.editCalendar(id, reminders: [], notifications: [])
            let cleared = try await listEntry(id)
            #expect((cleared["defaultReminders"] as? [Object] ?? []).isEmpty)
            let remaining = (cleared["notificationSettings"] as? Object)?["notifications"] as? [Object]
            #expect(remaining?.isEmpty ?? true)

            try await google.moneta.unsubscribe(id)
        } catch {
            try? await google.moneta.unsubscribe(id)
            throw error
        }
        #expect(try await google.call("GET", "users/me/calendarList/\(google.moneta.segment(id))").status == 404)
        #expect(try await listedIDs() == listed)
    }

    @Test func editReturnsWhatGoogleStoredEvenWhenGoogleKeepsTheOldValue() async throws {
        let id = testCalendar
        let original = try await google.moneta.calendar(id)
        func restore() async throws {
            _ = try await google.moneta.editCalendar(id, timeZone: original.timeZone, colorID: original.colorId)
        }
        let edited: CalendarListEntry
        let storedZone: String?
        let storedColor: String?
        do {
            edited = try await google.moneta.editCalendar(id, timeZone: "Etc/GMT+12", colorID: "0")
            storedZone = try await calendar(id)["timeZone"] as? String
            storedColor = try await listEntry(id)["colorId"] as? String
        } catch {
            try? await restore()
            throw error
        }
        try await restore()
        #expect(edited.timeZone == storedZone)
        #expect(edited.colorId == storedColor)
        #expect(storedZone == original.timeZone)
        #expect(storedColor == original.colorId)
        let restored = try await google.moneta.calendar(id)
        #expect(restored.timeZone == original.timeZone && restored.colorId == original.colorId)
    }

    @Test func renamingACalendarYouOwnDropsItsOverride() async throws {
        let id = testCalendar
        let name = try #require(try await calendar(id)["summary"] as? String)
        #expect(try await google.call("PATCH", "users/me/calendarList/\(google.moneta.segment(id))", body: #"{"summaryOverride":"Moneta e2e override"}"#).status == 200)
        let renamed = try await google.moneta.editCalendar(id, name: name)
        #expect(try await listEntry(id)["summaryOverride"] == nil)
        #expect(renamed.summaryOverride == nil)
        #expect(try await calendar(id)["summary"] as? String == name)
    }

    @Test func colorsMatchGoogle() async throws {
        let palette = try await google.moneta.colors()
        let expected = try await google.get("colors")
        for (kind, swatches) in [("calendar", palette.calendar), ("event", palette.event)] {
            let theirs = try #require(expected[kind] as? [String: Object])
            #expect(Set(theirs.keys) == Set(swatches.keys))
            for (id, swatch) in swatches {
                #expect(theirs[id]?["background"] as? String == swatch.background)
                #expect(theirs[id]?["foreground"] as? String == swatch.foreground)
            }
        }
    }

    @Test func settingsMatchGoogle() async throws {
        var ours: [String: String] = [:]
        for setting in try await google.moneta.settings() { ours[setting.id] = setting.value }
        var theirs: [String: String] = [:]
        for item in try await google.items("users/me/settings") {
            if let id = item["id"] as? String, let value = item["value"] as? String { theirs[id] = value }
        }
        #expect(!ours.isEmpty)
        #expect(ours == theirs)
    }
}
