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
