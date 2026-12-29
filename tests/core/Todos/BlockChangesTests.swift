import Foundation
import Testing

@testable import Moneta

private func calendar(_ blocks: [(id: String, todo: String?)]) throws -> LoadedCalendars {
    var loaded = LoadedCalendars()
    loaded.add(.calendars([try decode(CalendarListEntry.self, #"{"id":"work","summary":"Work","accessRole":"owner"}"#)]))
    let events = try blocks.map { block in
        let link = block.todo.map { #","extendedProperties":{"shared":{"monetaTodo":"\#($0)"}}"# } ?? ""
        var event = try decode(Event.self, #"{"id":"\#(block.id)","summary":"Milk","start":\#(timed("2027-01-04 09:00")),"end":\#(timed("2027-01-04 09:30"))\#(link)}"#)
        event.calendar = "work"
        return event
    }
    loaded.add(.events(events, calendar: "work"))
    return loaded
}

struct BlockChangesTests {
    @Test func aTodoDeletedOfflineLeavesTheCalendarAtOnceAndStaysAwayAfterARestart() async throws {
        let database = LocalDatabase()
        func phone() -> Todos { Moneta(backend: URL(string: "https://offline.test")!, sessionFile: "/dev/null", database: database).todos }
        let milk = Todo(title: "Milk"), eggs = Todo(title: "Eggs")
        var step = Todo(title: "Buy")
        step.parentId = milk.id
        for todo in [milk, eggs, step] { try await phone().add(todo) }
        let loaded = try calendar([("one", milk.id), ("two", eggs.id), ("three", nil), ("four", step.id)])
        try await phone().delete(milk.id)
        try await phone().edit(eggs.id) { $0.title = "Brown eggs" }
        let shown = loaded.events(shownIn: ["work"], with: ShownEvents(), blocks: try await phone().waitingBlocks)
        #expect(shown.map(\.id) == ["two", "three"])
        #expect(shown.map(\.summary) == ["Brown eggs", "Milk"])
    }

    @Test func aTodoThatCouldNotBeDeletedComesBack() throws {
        let loaded = try calendar([("one", "milk")])
        var changes = BlockChanges()
        changes.delete(["milk"])
        #expect(loaded.events(shownIn: ["work"], with: ShownEvents(), blocks: changes).isEmpty)
        var refused = BlockChanges()
        refused.delete(["milk"])
        changes.undo(refused)
        #expect(loaded.events(shownIn: ["work"], with: ShownEvents(), blocks: changes).map(\.id) == ["one"])
    }

    @Test func aNewTitleGivesWayOnceTheEventHasIt() throws {
        let events = try calendar([("one", "milk")]).events
        var changes = BlockChanges()
        changes.rename("milk", to: "Oat milk")
        changes.settle(events)
        #expect(changes.titles == ["milk": "Oat milk"])
        changes.settle([])
        #expect(changes.titles == ["milk": "Oat milk"])
        changes.settle(changes.applied(to: events))
        #expect(changes == BlockChanges())
        changes.rename("eggs", to: "Brown eggs")
        changes.settle(events)
        #expect(changes == BlockChanges())
    }
}
