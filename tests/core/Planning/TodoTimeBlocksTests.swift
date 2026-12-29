import Foundation
import Testing

@testable import Moneta

@Test func aBlockIsDoneWhenItCarriesTheSharedDoneMark() throws {
    let start = timed("2036-05-06 10:00")
    let open = try decode(Event.self, #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"shared":{"monetaTodo":"t1"}}}"#)
    let done = try decode(
        Event.self,
        #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"shared":{"monetaTodo":"t1","monetaDone":"true"}}}"#)
    let hidden = try decode(
        Event.self, #"{"id":"x","start":\#(start),"end":\#(start),"extendedProperties":{"private":{"monetaDone":"true"}}}"#)
    let plain = try event(start, start)
    #expect(!open.done)
    #expect(done.done)
    #expect(!hidden.done)
    #expect(!plain.done)
    #expect(open.extendedProperties?["shared"]?["monetaTodo"] == "t1")
}

@Test func aPlainTodoLeavesTheNotesAlone() {
    var edit = EventEdit()
    edit.block(Todo(title: "Water the plants"))
    #expect(edit.description == nil)
}

@Test func aScheduledTodoBringsItsNotes() throws {
    var todo = Todo(title: "Water the plants")
    todo.notes = "Two cups each"
    var edit = EventEdit()
    edit.block(todo)
    #expect(edit.description == "Two cups each")
    let existing = try decode(Event.self, #"{"id":"b","start":{"date":"2030-01-07"},"end":{"date":"2030-01-08"},"description":"Only the fern"}"#)
    var moved = EventEdit()
    moved.block(todo, over: existing)
    #expect(moved.description == nil)
    #expect(existing.notes(of: todo) == "Only the fern")
}
