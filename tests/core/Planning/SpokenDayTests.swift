import Testing

@testable import Moneta

@Test func aSpokenDayNamesEventsAndTodos() {
    let day = SpokenDay("today", events: [("Standup", "9:30 AM"), ("Lunch", "12 PM")], todos: ["Buy milk"])
    #expect(day.text == "You have 2 events today: Standup at 9:30 AM and Lunch at 12 PM. You also have 1 to-do: Buy milk.")
    #expect(SpokenDay("tomorrow", events: [], todos: ["Buy milk", "Call Mom"]).text == "You have 2 to-dos tomorrow: Buy milk and Call Mom.")
}

@Test func aSpokenDayWithAllDayEventsKeepsThemApart() {
    let day = SpokenDay("today", events: [("Holiday", nil), ("Lunch", "12 PM")], todos: [])
    #expect(day.text == "You have 2 events today: Holiday, all day; Lunch at 12 PM.")
}

@Test func anEmptyDayAndALongOneStayShort() {
    #expect(SpokenDay("today", events: [], todos: []).text == "You have nothing planned today.")
    let titles = (1...8).map { "Task \($0)" }
    #expect(SpokenDay("today", events: [], todos: titles).text == "You have 8 to-dos today: Task 1, Task 2, Task 3, Task 4, Task 5, and 3 more.")
}
