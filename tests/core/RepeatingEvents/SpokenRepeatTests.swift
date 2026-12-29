import Foundation
import Testing

@testable import Moneta

private let calendar = Calendar(identifier: .gregorian)
private let zone = TimeZone(identifier: "America/Los_Angeles")!

@Test(arguments: ["FREQ=DAILY", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE", "FREQ=MONTHLY;BYDAY=3TH", "FREQ=MONTHLY;BYDAY=-1FR", "FREQ=MONTHLY;BYMONTHDAY=15", "FREQ=YEARLY"])
func aRepeatKeepsItsMeaningWhenSpoken(rule: String) throws {
    let spoken = try #require(Repeat(rule: rule).spoken(in: calendar))
    #expect(Repeat(spoken)?.rule == rule)
}

@Test func aSpokenRepeatEndsWhenItSays() {
    let last = Calendar.gregorian(zone).date(from: DateComponents(year: 2027, month: 3, day: 1))!
    #expect(RepeatEnd(.never, in: zone) == .never)
    #expect(RepeatEnd(.afterOccurrences(4), in: zone) == .after(4))
    #expect(RepeatEnd(.afterDate(last), in: zone) == .on(DateComponents(year: 2027, month: 3, day: 1)))
}

@Test func aSpokenDateWithoutATimeIsADay() throws {
    let day = DateComponents(year: 2027, month: 1, day: 4)
    #expect(Due(day, in: zone) == .day(day))
    let timed = DateComponents(year: 2027, month: 1, day: 4, hour: 17, minute: 30)
    let due = try #require(Due(timed, in: zone))
    #expect(due == .at(Calendar.gregorian(zone).date(from: timed)!))
    #expect(due.spoken(in: zone) == timed)
}
