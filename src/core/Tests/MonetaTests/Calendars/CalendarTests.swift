import Foundation
import Testing

@testable import Moneta

@Test(arguments: [
    ("default", "default"),
    ("a@example.com", "user:a@example.com"),
    ("user:a@example.com", "user:a@example.com"),
    ("group:g@example.com", "group:g@example.com"),
    ("domain:example.com", "domain:example.com"),
    ("default:x", "user:default:x"),
])
func scopeArgumentNamesTheGoogleRule(argument: String, ruleID: String) {
    #expect(AclRule.Scope(argument: argument)?.ruleID == ruleID)
}

@Test func reminderArgumentReadsAMethodAndMinutes() {
    #expect(Reminder(argument: "email:30").map { "\($0.method):\($0.minutes)" } == "email:30")
    for bad in ["", "popup", "popup:x", "sms:10", "popup:10:5"] { #expect(Reminder(argument: bad) == nil) }
}

private func calendar(_ fields: String, id: String = "c") throws -> CalendarListEntry {
    try decode(CalendarListEntry.self, ##"{"id":"\##(id)","summary":"Team","backgroundColor":"#123456",\##(fields)}"##)
}

@Test func anOwnerRenamesForEveryoneAndOthersOnlyForThemselves() throws {
    let owned = try calendar(#""accessRole":"owner","summaryOverride":"Mine""#).applying(CalendarEdit(name: "New"))
    #expect(owned.summary == "New" && owned.summaryOverride == nil)
    let read = try calendar(#""accessRole":"reader""#).applying(CalendarEdit(name: "New"))
    #expect(read.summary == "Team" && read.name == "New")
}

@Test func anEditChangesOnlyWhatItNames() throws {
    let entry = try calendar(#""accessRole":"owner","defaultReminders":[{"method":"email","minutes":30}]"#)
    let colored = entry.applying(CalendarEdit(color: "#16a765"))
    #expect(colored.colorId == "8" && colored.backgroundColor == "#16a765")
    #expect(colored.name == "Team" && colored.defaultReminders?.count == 1)
    #expect(colored.applying(CalendarEdit(color: "#010203")).colorId == nil)
    #expect(entry.applying(CalendarEdit(reminders: [])).defaultReminders == [])
}

@Test func onlyTheDataOwnerDeletesACalendar() throws {
    #expect(try calendar(#""accessRole":"owner","primary":true"#).removal(for: "me@example.com") == nil)
    #expect(try calendar(#""accessRole":"owner""#).removal(for: "me@example.com") == .unsubscribe)
    #expect(try calendar(#""accessRole":"owner""#, id: "team@group.calendar.google.com").removal(for: "me@example.com") == .delete)
    #expect(try calendar(#""accessRole":"owner","dataOwner":"Me@example.com""#).removal(for: "me@example.com") == .delete)
    #expect(try calendar(#""accessRole":"owner","dataOwner":"sam@example.com""#).removal(for: "me@example.com") == .unsubscribe)
    #expect(try calendar(#""accessRole":"writer""#).removal(for: "me@example.com") == .unsubscribe)
}

@Test func theColorsKeepGooglesNumbers() {
    #expect(CalendarColor.all.count == 24)
    #expect(CalendarColor.named("#AC725E")?.id == "1" && CalendarColor.named("#a47ae2")?.id == "24")
    #expect(CalendarColor.named(nil) == nil)
}

@Test func sharingChangesOnePersonInPlace() {
    let rules = [AclRule(email: "Sam@example.com", role: .reader), AclRule(email: "kim@example.com", role: .writer)]
    #expect(rules.applying(AclRule(email: "sam@example.com", role: .owner)).map(\.role) == [.owner, .writer])
    #expect(rules.applying(AclRule(email: "sam@example.com", role: .none)).map(\.scope.value) == ["kim@example.com"])
    #expect(rules.applying(AclRule(email: "lee@example.com", role: .freeBusyReader)).count == 3)
}

@Test func aFailedChangeLeavesTheOthersInPlace() throws {
    var pending = Pending(try calendar(#""accessRole":"owner""#)) { $0.applying($1) }
    pending.add(CalendarEdit(name: "First", color: "#16a765"))
    pending.add(CalendarEdit(name: "Second"))
    #expect(pending.shown.name == "Second")
    pending.finishFirst(kept: false)
    #expect(pending.shown.name == "Second" && pending.shown.backgroundColor == "#123456")
    pending.saved = try calendar(#""accessRole":"owner","timeZone":"Asia/Tokyo""#)
    #expect(pending.shown.name == "Second" && pending.shown.timeZone == "Asia/Tokyo")
    pending.finishFirst(kept: true)
    #expect(pending.saved.name == "Second")
}

@Test func editingACalendarShowsItsNewDetails() {
    let calendar = CalendarListEntry(id: "work", name: "Work", color: "#4986e7", role: .owner)
    let edited = calendar.applying(CalendarEdit(description: "Office hours", timeZone: TimeZone(identifier: "Asia/Tokyo"), emails: [.agenda, .eventChange]))
    #expect(edited.description == "Office hours")
    #expect(edited.timeZone == "Asia/Tokyo")
    #expect(edited.emails == [.agenda, .eventChange])
    #expect(edited.applying(CalendarEdit(description: "", emails: [])).description == nil)
    #expect(edited.applying(CalendarEdit(name: "Job")).emails == [.agenda, .eventChange])
}
