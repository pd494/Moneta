import Foundation
import Testing

@testable import Moneta

private let now = Date(timeIntervalSince1970: 1_798_450_000)

private func event(_ id: String, _ start: Double, _ end: Double, calendar: String = "me", call: Bool = false) -> LiveEvent {
    LiveEvent(
        spot: EventSpot(event: id, calendar: calendar, account: nil, start: now + start * 60), title: id, end: now + end * 60,
        call: call ? URL(string: "https://meet.google.com/abc-defg-hij") : nil)
}

private func picked(_ events: [LiveEvent], _ limit: Int = 5, _ change: (inout LiveChoices) -> Void = { _ in }) -> [String] {
    var choices = LiveChoices()
    change(&choices)
    return choices.pick(limit, of: events, at: now).map(\.spot.event)
}

@Test func currentEventsComeBeforeTheNextOnes() {
    let events = [event("later", 90, 120), event("over", -60, 0), event("now", -10, 20), event("next", 30, 60)]
    #expect(picked(events) == ["now", "next", "later"])
    #expect(picked(events, 2) == ["now", "next"])
}

@Test func choicesDecideWhichEventsAreLive() {
    let events = [event("call", 10, 40, call: true), event("lunch", 20, 50), event("work", 30, 60, calendar: "work", call: true)]
    #expect(picked(events) { $0.kind = .calls } == ["call", "work"])
    #expect(picked(events) { $0.hidden = ["work"] } == ["call", "lunch"])
    #expect(picked(events) { $0.kind = .none }.isEmpty)
}

@Test func emptyAndVeryLongEventsAreNeverLive() {
    #expect(picked([event("reminder", 10, 10), event("trip", 10, 3000), event("flight", 10, 610)]) == ["flight"])
}

@Test func anEventAppearsAheadOfItsStart() {
    var choices = LiveChoices()
    choices.minutesBefore = 30
    #expect(choices.appears(event("review", 45, 90)) == now + 15 * 60)
}

@Test func aShortMoveKeepsTheSameLiveEvent() {
    let old = event("review", 10, 40)
    let later = event("review", 40, 70)
    #expect(old.moved(in: [event("lunch", 40, 70), event("review", 40, 70, calendar: "work"), later], at: now) == later)
    #expect(old.moved(in: [old, event("review", 1450, 1480)], at: now) == nil)
    #expect(event("review_20261228T100000Z", 10, 40).moved(in: [later], at: now) == later)
    #expect(event("review", -40, -10).moved(in: [later], at: now) == nil)
}

@Test func linksCarryAnyEventID() {
    let id = event("a&b=c|d é/?#", 0, 30, calendar: "team+x@example.com").id
    #expect(WidgetLink(WidgetLink.join(id).url()) == .join(id))
    #expect(WidgetLink(WidgetLink.event(id).url()) == .event(id))
    #expect(WidgetLink(URL(string: "moneta://join")!) == nil)
    #expect(!WidgetLink.join(id).leavesCard && WidgetLink.event(id).leavesCard)
}

@Test(arguments: ["👩🏽‍💻", "會議", "a", "\""]) func longTextFitsInALiveActivity(_ letter: String) throws {
    let long = String(repeating: letter, count: 3000)
    let call = URL(string: "https://zoom.us/j/" + String(repeating: "1", count: 1900))
    let event = LiveEvent(spot: EventSpot(event: "x", calendar: "me", account: nil, start: now), title: long, end: now + 60, place: long, call: call)
    #expect(event.call != nil)
    #expect(try JSONEncoder().encode(event).count < 3700)
}

@Test func theLongestLiveEventLeavesRoomInAnActivity() throws {
    let long = String(repeating: "🎂/", count: 2000)
    let id = String(repeating: "a", count: 200)
    let link = "https://meet.google.com/" + String(repeating: "a/", count: 735)
    let event = LiveEvent(
        spot: EventSpot(event: id, calendar: id, account: "someone@example.com", start: now), title: long, end: now + 1800, color: "#6F63D9", place: long,
        call: URL(string: link))
    #expect(event.call != nil)
    #expect(try JSONEncoder().encode(event).count < 4096 - 200)
}
