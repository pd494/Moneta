import Foundation
import Testing
@testable import Moneta

private func event(_ title: String = "Tea", more: String = "") throws -> Event {
    let start = timed("2027-01-04 10:00"), end = timed("2027-01-04 10:30"), shared = #""extendedProperties":{"shared":{"monetaZoom":"9"}}"#
    return try decode(Event.self, #"{"id":"a","summary":"\#(title)","start":\#(start),"end":\#(end),\#(shared)\#(more)}"#)
}

private func write(_ call: EventWrite.Call, removed: [Event], added: [Event]) -> EventWrite {
    EventWrite(call, change: LoadedCalendars.Change(removed: removed, added: added))
}

@Test func aZoomMeetingFollowsItsEvent() throws {
    let edit = EventWrite.Call.edit("a", calendar: "me", scope: .this, EventEdit())
    #expect(Zoom.changes(of: write(edit, removed: [try event()], added: [try event("Coffee")])).updated.keys.sorted() == ["9"])
    let same = Zoom.changes(of: write(edit, removed: [try event()], added: [try event()]))
    #expect(same.updated.isEmpty && same.deleted.isEmpty)
    #expect(Zoom.changes(of: write(.delete("a", calendar: "me", scope: .this, notify: .none), removed: [try event()], added: [])).deleted == ["9"])
}

@Test func anothersMeetingAndTheMeetingOfASeriesAreLeftAlone() throws {
    let delete = EventWrite.Call.delete("a", calendar: "me", scope: .this, notify: .none)
    let others = try event("Tea", more: #","organizer":{"email":"jo@example.com","self":false}"#), day = try event("Tea", more: #","recurringEventId":"s""#)
    #expect(Zoom.changes(of: write(delete, removed: [others, day], added: [])).deleted.isEmpty)
    #expect(Zoom.changes(of: write(delete, removed: [try event("Tea", more: #","recurrence":["RRULE:FREQ=DAILY"]"#)], added: [])).deleted.isEmpty)
}

@Test func turningZoomOffDeletesTheMeetingAndItsMark() throws {
    var edit = EventEdit()
    edit.zoom = false
    #expect(Zoom.changes(of: write(.edit("a", calendar: "me", scope: .this, edit), removed: [try event()], added: [try event()])).deleted == ["9"])
    #expect(edit.savedProperties == ["monetaZoom": ""])
}

@Test func aNewMeetingJoinsThePlace() throws {
    let created = write(.create(EventEdit(), calendar: "me"), removed: [], added: []).adding(Zoom.Meeting(id: "9", joinURL: "https://zoom.us/j/9"), at: "Studio B")
    #expect(created.edit?.location == "Studio B, https://zoom.us/j/9")
    #expect(created.edit?.properties == ["monetaZoom": "9"])
}

@Test func aRepeatingMeetingHasNoFixedTime() throws {
    #expect(Zoom.body(of: try event()) == ["topic": .string("Tea"), "type": .number(2), "start_time": .string("2027-01-04T15:00:00Z"), "duration": .number(30), "timezone": .string("America/New_York")])
    #expect(Zoom.body(of: try event("Tea", more: #","recurrence":["RRULE:FREQ=DAILY"]"#)) == ["topic": .string("Tea"), "type": .number(3)])
}
