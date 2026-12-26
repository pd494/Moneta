import Foundation
import Testing

@testable import Moneta

private let local = Calendar.gregorian(newYork)

private func ny(_ text: String) -> Date { at(text, newYork) }

@Test func aTimeSnapsToTheNearestQuarterHour() {
    #expect(EventDrag.snapped(ny("2027-01-04 09:07"), calendar: local) == ny("2027-01-04 09:00"))
    #expect(EventDrag.snapped(ny("2027-01-04 09:08"), calendar: local) == ny("2027-01-04 09:15"))
    #expect(EventDrag.snapped(ny("2027-01-04 23:55"), calendar: local) == ny("2027-01-05 00:00"))
}

@Test func aHeldSlotMakesAnHourFromTheQuarterAbove() {
    let held = EventDrag.held(at: ny("2027-01-04 14:44"), calendar: local)
    #expect(held.start == ny("2027-01-04 14:30"))
    #expect(held.end == ny("2027-01-04 15:30"))
}

@Test func aSweepGrowsDownOrUpFromItsAnchorAndKeepsOneSlot() {
    let anchor = ny("2027-01-04 10:00")
    #expect(EventDrag.swept(from: anchor, to: ny("2027-01-04 11:20"), calendar: local) == (anchor, ny("2027-01-04 11:15")))
    #expect(EventDrag.swept(from: anchor, to: ny("2027-01-04 10:02"), calendar: local) == (anchor, ny("2027-01-04 10:15")))
    #expect(EventDrag.swept(from: anchor, to: ny("2027-01-04 08:50"), calendar: local) == (ny("2027-01-04 08:45"), ny("2027-01-04 10:15")))
}

@Test func aMoveOnTheNightTheClockSkipsFollowsTheFingerOnTheWallClock() {
    let drag = EventDrag(start: ny("2027-03-14 01:30"), end: ny("2027-03-14 03:30"), handle: .move, at: ny("2027-03-14 03:15"))
    let moved = drag.times(at: ny("2027-03-14 05:15"), on: ny("2027-03-14"), calendar: local)
    #expect(moved.start == ny("2027-03-14 03:30"))
    #expect(moved.end == ny("2027-03-14 04:30"))
}

@Test func aMoveKeepsTheGrabOffsetAndTheLength() {
    let drag = EventDrag(start: ny("2027-01-04 09:00"), end: ny("2027-01-04 10:30"), handle: .move, at: ny("2027-01-04 09:40"))
    let moved = drag.times(at: ny("2027-01-06 13:47"), on: ny("2027-01-06"), calendar: local)
    #expect(moved.start == ny("2027-01-06 13:00"))
    #expect(moved.end == ny("2027-01-06 14:30"))
}

@Test func aMoveStaysInsideTheDayUnderTheFinger() {
    let drag = EventDrag(start: ny("2027-01-04 09:00"), end: ny("2027-01-04 10:00"), handle: .move, at: ny("2027-01-04 09:50"))
    #expect(drag.times(at: ny("2027-01-05 00:10"), on: ny("2027-01-05"), calendar: local).start == ny("2027-01-05 00:00"))
    #expect(drag.times(at: ny("2027-01-06 01:00"), on: ny("2027-01-05"), calendar: local).start == ny("2027-01-05 23:00"))
}

@Test func aLongMoveEndsByMidnight() {
    let drag = EventDrag(start: ny("2027-01-04 09:00"), end: ny("2027-01-04 11:00"), handle: .move, at: ny("2027-01-04 09:00"))
    #expect(drag.times(at: ny("2027-01-05 23:45"), on: ny("2027-01-05"), calendar: local) == (ny("2027-01-05 22:00"), ny("2027-01-06 00:00")))
}

@Test func aHeldSlotNearMidnightStaysInItsDay() {
    #expect(EventDrag.held(at: ny("2027-01-04 23:40"), calendar: local) == (ny("2027-01-04 23:00"), ny("2027-01-05 00:00")))
    #expect(EventDrag.held(at: ny("2027-01-04 23:40"), calendar: local, length: 1800) == (ny("2027-01-04 23:30"), ny("2027-01-05 00:00")))
    #expect(EventDrag.held(at: ny("2027-01-04 15:00"), calendar: local, length: 86_400) == (ny("2027-01-04 00:00"), ny("2027-01-05 00:00")))
}

@Test func aShortEventKeepsItsLengthUntilTheFingerPassesASlot() {
    let start = ny("2027-01-04 09:00")
    let end = ny("2027-01-04 09:10")
    let bottom = EventDrag(start: start, end: end, handle: .end, at: end)
    #expect(bottom.times(at: ny("2027-01-04 09:05"), on: start, calendar: local) == (start, end))
    #expect(bottom.times(at: ny("2027-01-04 09:40"), on: start, calendar: local) == (start, ny("2027-01-04 09:40")))
    let top = EventDrag(start: start, end: end, handle: .start, at: start)
    #expect(top.times(at: ny("2027-01-04 09:05"), on: start, calendar: local) == (start, end))
}

@Test func aResizeNeverGoesBelowFifteenMinutes() {
    let start = ny("2027-01-04 09:00")
    let end = ny("2027-01-04 10:00")
    let top = EventDrag(start: start, end: end, handle: .start, at: start)
    #expect(top.times(at: ny("2027-01-04 08:22"), on: start, calendar: local) == (ny("2027-01-04 08:15"), end))
    #expect(top.times(at: ny("2027-01-04 11:00"), on: start, calendar: local) == (ny("2027-01-04 09:45"), end))
    let bottom = EventDrag(start: start, end: end, handle: .end, at: end)
    #expect(bottom.times(at: ny("2027-01-04 12:08"), on: start, calendar: local) == (start, ny("2027-01-04 12:15")))
    #expect(bottom.times(at: ny("2027-01-04 08:00"), on: start, calendar: local) == (start, ny("2027-01-04 09:15")))
}

@Test func aGridHourBecomesAWallClockTime() {
    #expect(EventDrag.time(on: ny("2027-01-04"), hour: 9.5, calendar: local) == ny("2027-01-04 09:30"))
    #expect(EventDrag.time(on: ny("2027-01-04"), hour: 24, calendar: local) == ny("2027-01-05 00:00"))
    #expect(EventDrag.time(on: ny("2027-01-04"), hour: -2, calendar: local) == ny("2027-01-04 00:00"))
    #expect(EventDrag.time(on: ny("2027-03-14"), hour: 15, calendar: local) == ny("2027-03-14 15:00"))
    #expect(EventDrag.time(on: ny("2027-03-14"), hour: 2.5, calendar: local) == ny("2027-03-14 03:00"))
}

@Test func anOvernightEventMovesFreelyFromItsSecondDay() {
    let drag = EventDrag(start: ny("2027-01-04 23:00"), end: ny("2027-01-05 01:00"), handle: .move, at: ny("2027-01-05 00:30"))
    #expect(drag.times(at: ny("2027-01-05 00:30"), on: ny("2027-01-05"), calendar: local) == (ny("2027-01-04 23:00"), ny("2027-01-05 01:00")))
    #expect(drag.times(at: ny("2027-01-05 00:00"), on: ny("2027-01-05"), calendar: local) == (ny("2027-01-04 22:30"), ny("2027-01-05 00:30")))
    #expect(drag.times(at: ny("2027-01-05 02:00"), on: ny("2027-01-05"), calendar: local).start == ny("2027-01-05 00:30"))
}

@Test func touchingAHandleOffItsEdgeChangesNothing() {
    let start = ny("2027-01-04 09:00")
    let end = ny("2027-01-04 10:00")
    let top = EventDrag(start: start, end: end, handle: .start, at: ny("2027-01-04 09:10"))
    #expect(top.times(at: ny("2027-01-04 09:10"), on: start, calendar: local) == (start, end))
    #expect(top.times(at: ny("2027-01-04 08:40"), on: start, calendar: local) == (ny("2027-01-04 08:30"), end))
    let bottom = EventDrag(start: start, end: end, handle: .end, at: ny("2027-01-04 09:52"))
    #expect(bottom.times(at: ny("2027-01-04 09:52"), on: start, calendar: local) == (start, end))
}

@Test func draggingDownAndBackToTheStartKeepsTheOriginalTimes() {
    let start = ny("2027-01-04 09:05")
    let end = ny("2027-01-04 09:50")
    let finger = ny("2027-01-04 09:22")
    for handle in [EventDrag.Handle.move, .start, .end] {
        let drag = EventDrag(start: start, end: end, handle: handle, at: finger)
        #expect(drag.times(at: ny("2027-01-04 09:24"), on: start, calendar: local) == (start, end))
        #expect(drag.times(at: finger, on: start, calendar: local) == (start, end))
    }
    let move = EventDrag(start: start, end: end, handle: .move, at: finger)
    #expect(move.times(at: ny("2027-01-04 11:22"), on: start, calendar: local) == (ny("2027-01-04 11:05"), ny("2027-01-04 11:50")))
}
