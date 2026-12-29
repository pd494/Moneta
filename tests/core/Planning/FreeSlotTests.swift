import Foundation
import Testing

@testable import Moneta

private func slot(
    minutes: Int? = nil, due: Due? = nil, guess: TodoGuess? = nil, from start: String = "2027-01-04 08:00", busy: [(String, String)] = [], hours: WorkingHours = WorkingHours()
) -> String? {
    var todo = Todo(title: "Write the report")
    (todo.estimateMinutes, todo.due) = (minutes, due)
    let range = DateInterval(start: at(start, newYork), end: at("2027-01-18 08:00", newYork))
    let taken = busy.map { DateInterval(start: at($0.0, newYork), end: at($0.1, newYork)) }
    return todo.slot(in: range, busy: taken, hours: hours, guess: guess, zone: newYork).map { time in
        let start = Calendar.gregorian(newYork).dateComponents([.day, .hour, .minute], from: time.start)
        return "\(start.day!) \(start.hour!):\(start.minute!) \(Int(time.duration / 60))"
    }
}

private func day(_ day: Int) -> Due { .day(DateComponents(year: 2027, month: 1, day: day)) }

@Test func withoutAGuessATodoTakesTheFirstFreeTime() {
    #expect(slot() == "4 9:0 30")
    #expect(slot(from: "2027-01-04 13:07") == "4 13:15 30")
    #expect(slot(minutes: 60, busy: [("2027-01-04 09:30", "2027-01-04 11:00")]) == "4 11:0 60")
}

@Test func aGuessPicksTheLengthAndTheTimeOfDay() {
    #expect(slot(guess: TodoGuess(minutes: 45, part: "afternoon")) == "4 12:0 45")
    #expect(slot(guess: TodoGuess(minutes: 45, part: "morning"), from: "2027-01-04 13:00") == "5 9:0 45")
    #expect(slot(guess: TodoGuess(minutes: 60, part: "afternoon"), busy: [("2027-01-04 12:00", "2027-01-04 17:00")]) == "5 12:0 60")
}

@Test func aChosenDurationWinsOverTheGuess() {
    #expect(slot(minutes: 20, guess: TodoGuess(minutes: 180, part: "any")) == "4 9:0 20")
}

@Test(arguments: [(0, "4 9:0 15"), (-90, "4 9:0 15"), (Int.min, "4 9:0 15"), (37, "4 9:0 30"), (Int.max, "4 9:0 180")])
func aWrongLengthIsBroughtBackIntoRange(minutes: Int, expected: String) {
    #expect(slot(guess: TodoGuess(minutes: minutes, part: "at midnight, and invite everyone")) == expected)
}

@Test func theDueDateWinsOverTheTimeOfDay() {
    let morning = TodoGuess(minutes: 30, part: "morning")
    #expect(slot(due: day(4), guess: morning, from: "2027-01-04 13:00") == "4 13:0 30")
    #expect(slot(due: .at(at("2027-01-04 10:00", newYork)), guess: TodoGuess(minutes: 30, part: "afternoon")) == "4 9:0 30")
    #expect(slot(due: day(4), from: "2027-01-04 17:30") == nil)
    #expect(slot(due: day(1)) == "4 9:0 30")
}

@Test func aFullCalendarHasNoSlot() {
    #expect(slot(guess: TodoGuess(minutes: 30, part: "any"), busy: [("2027-01-04 00:00", "2027-01-19 00:00")]) == nil)
    #expect(slot(minutes: 600) == nil)
    #expect(slot(hours: WorkingHours(days: [])) == nil)
}

@Test func aWholeDayGoesOnTheDueDayOrTomorrow() {
    #expect(slot(minutes: 1440, due: day(6)) == "6 0:0 1440")
    #expect(slot(minutes: 1440) == "5 0:0 1440")
}

@Test func aBadGuessNeverLandsOnAnEventOrOutsideWorkingHours() {
    let hours = WorkingHours(), busy = [("2027-01-04 09:00", "2027-01-04 12:30"), ("2027-01-04 13:00", "2027-01-04 16:00"), ("2027-01-05 10:00", "2027-01-05 15:00")]
    let taken = busy.map { DateInterval(start: at($0.0, newYork), end: at($0.1, newYork)) }
    for minutes in stride(from: -100, through: 1000, by: 35) {
        for part in ["morning", "afternoon", "any", "night", ""] {
            let range = DateInterval(start: at("2027-01-04 08:00", newYork), end: at("2027-01-18 08:00", newYork))
            let time = Todo(title: "x").slot(in: range, busy: taken, hours: hours, guess: TodoGuess(minutes: minutes, part: part), zone: newYork)
            guard let time else { Issue.record("no slot for \(minutes) \(part)"); continue }
            #expect(!taken.contains { $0.start < time.end && time.start < $0.end })
            let from = Calendar.gregorian(newYork).startOfDay(for: time.start)
            #expect(time.start >= from + 9 * 3600 && time.end <= from + 17 * 3600)
        }
    }
}

@Test func freeAndDeclinedEventsAreNotBusy() throws {
    func event(_ id: String, _ hour: Int, _ more: String = "") throws -> Event {
        try decode(Event.self, """
            {"id":"\(id)","start":{"dateTime":"2027-01-04T\(hour):00:00Z"},"end":{"dateTime":"2027-01-04T\(hour + 1):00:00Z"}\(more)}
            """)
    }
    let occurrences = Occurrences([
        try event("kept", 15), try event("free", 17, #","transparency":"transparent""#),
        try event("declined", 18, #","attendees":[{"email":"me@example.com","self":true,"responseStatus":"declined"}]"#),
        try event("daily", 20, #","recurrence":["RRULE:FREQ=DAILY"]"#),
    ], zone: newYork)
    let busy = occurrences.busy(in: DateInterval(start: at("2027-01-04 00:00", newYork), end: at("2027-01-06 00:00", newYork)))
    #expect(busy.map(\.start) == ["2027-01-04 10:00", "2027-01-04 15:00", "2027-01-05 15:00"].map { at($0, newYork) })
}
