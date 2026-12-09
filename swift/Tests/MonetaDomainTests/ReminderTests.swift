import Foundation
import MonetaDomain
import Testing

struct ReminderTests {
    @Test(arguments: [0, 10, 40_320])
    func `reminders from zero to four weeks are allowed`(minutes: Int) throws {
        #expect(try Reminder(.popup, minutesBefore: minutes).minutesBefore == minutes)
    }

    @Test(arguments: [-1, 40_321])
    func `reminders outside zero to four weeks are rejected`(minutes: Int) {
        #expect(throws: DomainError.reminderOutOfRange(minutes: minutes)) { try Reminder(.email, minutesBefore: minutes) }
    }

    @Test func `an event holds at most five reminders`() throws {
        let reminders = try (1...6).map { try Reminder(.popup, minutesBefore: $0) }
        #expect(try ReminderSet(Array(reminders.prefix(5))).items.count == 5)
        #expect(throws: DomainError.tooManyReminders(6)) { try ReminderSet(reminders) }
    }

    @Test func `stored reminder sets are checked again when read`() {
        let six = (1...6).map { #"{"method":"popup","minutesBefore":\#($0)}"# }.joined(separator: ",")
        let outOfRange = #"[{"method":"popup","minutesBefore":50000}]"#

        #expect(throws: (any Error).self) { try JSONDecoder().decode(ReminderSet.self, from: Data("[\(six)]".utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(ReminderSet.self, from: Data(outOfRange.utf8)) }
    }
}
