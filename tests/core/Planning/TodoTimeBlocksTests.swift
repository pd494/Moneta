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

@Test(arguments: [
    (nil, "https://github.com/example/app/issues/82"),
    ("", "https://github.com/example/app/issues/82"),
    ("Bring slides", "Bring slides\nhttps://github.com/example/app/issues/82"),
    ("See https://github.com/example/app/issues/82", nil),
] as [(String?, String?)])
func aScheduledIssueKeepsItsLinkInTheNotes(notes: String?, written: String?) throws {
    let todo = try linkedTodo()
    let existing = try notes.map { notes in
        try JSONDecoder().decode(Event.self, from: Data(#"{"id":"b","start":{"date":"2030-01-07"},"end":{"date":"2030-01-08"},"description":"\#(notes)"}"#.utf8))
    }
    var scheduled = EventEdit(), moved = EventEdit()
    scheduled.block(todo, over: existing)
    moved.keepLink(of: todo, over: existing)
    #expect(scheduled.description == written)
    #expect(moved.description == written)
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

@Test func theCardShowsTheNotesWithoutTheIssueLink() throws {
    var todo = try linkedTodo()
    let link = "https://github.com/example/app/issues/82"
    let noted = try decode(Event.self, #"{"id":"b","start":{"date":"2030-01-07"},"end":{"date":"2030-01-08"},"description":"Bring slides\n\#(link)"}"#)
    let bare = try decode(Event.self, #"{"id":"b","start":{"date":"2030-01-07"},"end":{"date":"2030-01-08"},"description":"\#(link)"}"#)
    #expect(noted.notes(of: todo) == "Bring slides")
    todo.notes = "From the to-do"
    #expect(bare.notes(of: todo) == "From the to-do")
}

func linkedTodo() throws -> Todo {
    let json = #"{"number":82,"title":"Fix sync","state":"open","html_url":"https://github.com/example/app/issues/82","repository_url":"https://api.github.com/repos/example/app"}"#
    return Todo(try JSONDecoder().decode(GitHubIssue.self, from: Data(json.utf8)).issue)
}
