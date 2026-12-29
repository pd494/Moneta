import Foundation
import Testing

@testable import Moneta

private func todo(_ id: String, minutes: Int? = nil, due: String? = nil, _ priority: Priority? = nil) throws -> Todo {
    var todo = Todo(id: id, title: id)
    (todo.estimateMinutes, todo.priority) = (minutes, priority)
    if let due { todo.due = try decode(Due.self, #"{"day":"\#(due)"}"#) }
    return todo
}

private func plan(_ todos: [Todo], from start: String = "2027-01-04 08:00", busy: [(String, String)] = []) -> [String] {
    let range = DateInterval(start: at(start, newYork), end: at("2027-01-08 23:00", newYork))
    let taken = busy.map { DateInterval(start: at($0.0, newYork), end: at($0.1, newYork)) }
    return TodoPlan.fit(todos, in: range, busy: taken, hours: WorkingHours(), zone: newYork).map { plan in
        let time = Calendar.gregorian(newYork).dateComponents([.day, .hour, .minute], from: plan.time.start)
        return "\(plan.id) \(time.day!) \(time.hour!):\(time.minute!) \(Int(plan.time.duration / 60))"
    }
}

@Test func aTodoTakesTheFirstFreeTimeItFitsIn() throws {
    #expect(try plan([todo("a", minutes: 60), todo("b")], busy: [("2027-01-04 09:30", "2027-01-04 11:00")]) == ["b 4 9:0 30", "a 4 11:0 60"])
}

@Test func dueTodosGoFirstAndThenTheImportantOnes() throws {
    let todos = try [todo("plain"), todo("high", .high), todo("friday", due: "2027-01-08"), todo("late", due: "2026-12-30"), todo("spring", due: "2027-04-01")]
    #expect(plan(todos) == ["late 4 9:0 30", "friday 4 9:30 30", "high 4 10:0 30", "plain 5 9:0 30"])
}

@Test func aPlanStartsOnAQuarterHourAndSkipsWhatDoesNotFit() throws {
    #expect(try plan([todo("a"), todo("long", minutes: 600)], from: "2027-01-04 13:07") == ["a 4 13:15 30"])
}

@Test func todosDueSoonDoNotWaitForAnotherDay() throws {
    #expect(try plan((1...4).map { try todo("\($0)", due: "2027-01-04") }) == ["1 4 9:0 30", "2 4 9:30 30", "3 4 10:0 30", "4 4 10:30 30"])
}
