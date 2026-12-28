import Foundation
import Testing

@testable import Moneta

private let zone = TimeZone(identifier: "America/New_York")!
private let calendar = Calendar.gregorian(zone)

private func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func event(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false, todo: String? = nil) -> WidgetSnapshot.Event {
    WidgetSnapshot.Event(id: id, title: id, start: start, end: end, allDay: allDay, todo: todo)
}

private func day(_ date: Date, _ events: [WidgetSnapshot.Event] = [], todos: [WidgetSnapshot.Todo] = [], lastDone: Date? = nil) -> WidgetDay {
    WidgetSnapshot(events: events, eventsEnd: at(31), todos: todos, lastDone: lastDone).day(at: date, in: calendar)
}

@Test func theHeadlineIsTheRunningEventUntilTheNextOneIsNear() {
    let events = [event("focus", at(28, 9), at(28, 17)), event("review", at(28, 14), at(28, 15)), event("call", at(28, 16), at(28, 16, 30))]
    #expect(day(at(28, 8), events).headline?.id == "focus")
    #expect(day(at(28, 13, 49), events).headline?.id == "focus")
    #expect(day(at(28, 13, 50), events).headline?.id == "review")
    #expect(day(at(28, 14, 30), events).headline?.id == "review")
    #expect(day(at(28, 14, 30), events).then?.id == "call")
    #expect(day(at(28, 15), events).headline?.id == "focus")
    #expect(day(at(28, 17), events).headline == nil)
}

@Test func eventsThatStartTogetherBothShow() {
    let together = day(at(28, 8), [event("a", at(28, 9), at(28, 10)), event("b", at(28, 9), at(28, 11))])
    #expect(together.headline?.id == "a")
    #expect(together.then?.id == "b")
}

@Test func anEmptyEveningPointsToTomorrow() {
    let evening = day(at(28, 20), [event("lunch", at(28, 12), at(28, 13)), event("standup", at(29, 9), at(29, 10)), event("later", at(30, 9), at(30, 10))])
    #expect(evening.timed.isEmpty)
    #expect(evening.headline == nil)
    #expect(evening.tomorrow?.id == "standup")
    #expect(day(at(28, 20), [event("later", at(30, 9), at(30, 10))]).tomorrow == nil)
}

@Test func anAllDayEventIsTheHeadlineOnlyWhenNothingTimedIsLeft() {
    let events = [event("holiday", at(28), at(29), allDay: true), event("lunch", at(28, 12), at(28, 13))]
    #expect(day(at(28, 9), events).headline?.id == "lunch")
    #expect(day(at(28, 13), events).headline?.id == "holiday")
    #expect(day(at(29), events).allDay.isEmpty)
}

@Test func anEventPastMidnightStaysUntilItEnds() {
    let party = [event("party", at(28, 22), at(29, 1))]
    #expect(day(at(29, 0, 30), party).headline?.id == "party")
    #expect(day(at(29, 1), party).headline == nil)
}

@Test func anEventJustAfterMidnightGetsItsHeadStart() {
    let flight = [event("dinner", at(28, 23), at(29)), event("flight", at(29, 0, 5), at(29, 3))]
    #expect(day(at(28, 23, 50), flight).headline?.id == "dinner")
    #expect(day(at(28, 23, 55), flight).headline?.id == "flight")
    #expect(day(at(28, 23, 55), flight.suffix(1)).headline?.id == "flight")
}

@Test func theAgendaKeepsRoomForTimedEvents() {
    let days = ["a", "b", "c"].map { event($0, at(28), at(29), allDay: true) }
    let timed = (9...12).map { event("\($0)", at(28, $0), at(28, $0 + 1)) }
    #expect(day(at(28, 8), days + timed).agenda(rows: 3).map(\.id) == ["a", "9", "10"])
    #expect(day(at(28, 8), days + timed.prefix(1)).agenda(rows: 3).map(\.id) == ["a", "b", "9"])
    #expect(day(at(28, 8), days).agenda(rows: 5).map(\.id) == ["a", "b", "c"])
}

@Test func todosForLaterDaysWaitAndScheduledOnesComeFirst() {
    let todos = [
        WidgetSnapshot.Todo(id: "someday", title: ""),
        WidgetSnapshot.Todo(id: "missed", title: "", time: at(27, 9)),
        WidgetSnapshot.Todo(id: "dueTomorrow", title: "", due: at(29)),
        WidgetSnapshot.Todo(id: "plannedTomorrow", title: "", time: at(29, 9), due: at(28)),
        WidgetSnapshot.Todo(id: "afternoon", title: "", time: at(28, 15)),
        WidgetSnapshot.Todo(id: "morning", title: "", time: at(28, 9)),
    ]
    let today = day(at(28, 8), todos: todos)
    #expect(today.todos.map(\.id) == ["morning", "afternoon", "someday", "missed"])
    #expect(today.todos.last?.time == nil)
    #expect(day(at(29), todos: todos).todos.count == 6)
}

@Test func aScheduledTodoReturnsToTheListWhenItsTimePasses() {
    let block = [event("block", at(28, 9), at(28, 10), todo: "milk")]
    let todos = [WidgetSnapshot.Todo(id: "milk", title: "", time: at(28, 9))]
    #expect(day(at(28, 9, 30), block, todos: todos).unplannedTodos.isEmpty)
    #expect(day(at(28, 10), block, todos: todos).unplannedTodos.map(\.id) == ["milk"])
}

@Test func finishedTodosLastUntilMidnight() {
    #expect(day(at(28, 20), lastDone: at(28)).finishedTodos)
    #expect(!day(at(29), lastDone: at(28)).finishedTodos)
    #expect(!day(at(28, 20), todos: [WidgetSnapshot.Todo(id: "a", title: "")], lastDone: at(28)).finishedTodos)
    #expect(!day(at(28, 20)).finishedTodos)
}

@Test func theTimelineChangesAtEveryEdgeAndMidnight() {
    let snapshot = WidgetSnapshot(events: [
        event("past", at(28, 7), at(28, 8)), event("running", at(28, 9), at(28, 11)), event("next", at(28, 11), at(28, 12)),
        event("holiday", at(28), at(31), allDay: true), event("tomorrow", at(29, 9), at(29, 10)), event("later", at(30, 9), at(30, 10)),
    ], eventsEnd: at(31))
    #expect(snapshot.changes(from: at(28, 10), in: calendar) == [
        at(28, 10), at(28, 10, 50), at(28, 11), at(28, 12), at(29), at(29, 8, 50), at(29, 9), at(29, 10),
    ])
}

@Test func eventsAreUnknownPastTheEndOfTheSnapshot() {
    let snapshot = WidgetSnapshot(eventsEnd: at(29))
    #expect(snapshot.day(at: at(28, 23), in: calendar).knowsEvents)
    #expect(!snapshot.day(at: at(29), in: calendar).knowsEvents)
    #expect(!WidgetSnapshot().day(at: at(28), in: calendar).knowsEvents)
}

@Test func widgetLinksSurviveTheRoundTrip() {
    #expect(WidgetLink.day(at(28, 15)).url(in: zone).absoluteString == "moneta://day/2026-12-28")
    #expect(WidgetLink(URL(string: "moneta://day/2026-12-28")!, in: zone) == .day(at(28)))
    #expect(WidgetLink(WidgetLink.todos.url()) == .todos)
    #expect(WidgetLink(URL(string: "moneta://day/soon")!) == nil)
    #expect(WidgetLink(URL(string: "moneta://oauth?code=1")!) == nil)
    #expect(WidgetLink(URL(string: "https://day/2026-12-28")!) == nil)
}

@Test func theSnapshotSurvivesEncoding() throws {
    let snapshot = WidgetSnapshot(events: [event("a", at(28, 9), at(28, 10))], eventsEnd: at(31), todos: [WidgetSnapshot.Todo(id: "t", title: "🥛", emoji: "🛒", due: at(28))], lastDone: at(28))
    #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
}
