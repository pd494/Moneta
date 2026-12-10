import Foundation
import Testing

@testable import Moneta

@Test func ruleIDNamesTheScope() {
    #expect(AclRule.Scope(type: .user, value: "a@example.com").ruleID == "user:a@example.com")
    #expect(AclRule.Scope(type: .default, value: nil).ruleID == "default")
}

@Test(arguments: [
    ("default", AclRule.ScopeType.default, String?.none),
    ("a@example.com", .user, "a@example.com"),
    ("user:a@example.com", .user, "a@example.com"),
    ("group:g@example.com", .group, "g@example.com"),
    ("domain:example.com", .domain, "example.com"),
    ("default:x", .user, "default:x"),
])
func scopeArgumentKeepsTheDefaultScopeWithoutAValue(argument: String, type: AclRule.ScopeType, value: String?) throws {
    let scope = try #require(AclRule.Scope(argument: argument))
    #expect(scope.type == type)
    #expect(scope.value == value)
}

@Test func reminderArgumentReadsAMethodAndMinutes() throws {
    let reminder = try #require(Reminder(argument: "email:30"))
    #expect(reminder.method == .email)
    #expect(reminder.minutes == 30)
    for bad in ["", "popup", "popup:x", "sms:10", "popup:10:5"] { #expect(Reminder(argument: bad) == nil) }
}

@Test func timesPrintInTheGivenZone() throws {
    let date = try Date("2026-12-10T18:00:00Z", strategy: .iso8601)
    #expect(date.formatted(in: try #require(TimeZone(identifier: "Asia/Kolkata"))) == "2026-12-10T23:30:00+05:30")
    #expect(date.formatted(in: try #require(TimeZone(identifier: "America/Los_Angeles"))) == "2026-12-10T10:00:00-08:00")
    #expect(date.formatted(in: try #require(TimeZone(identifier: "UTC"))) == "2026-12-10T18:00:00Z")
}
