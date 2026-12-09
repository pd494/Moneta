import Foundation
import MonetaDomain
import Testing

struct EventKindTests {
    static let kinds: [EventKind] = [
        .standard,
        .focusTime(FocusTime(doNotDisturb: true, autoDecline: .allConflicts)),
        .outOfOffice(OutOfOffice(autoDecline: .newConflicts, declineMessage: "Away")),
        .workingLocation(.home),
        .birthday(Birthday(kind: .birthday)),
        .fromGmail,
    ]

    let oneDay = EventTime.allDay(DayRange(day: CivilDate(year: 2026, month: 12, day: 10)!))
    let twoDays = EventTime.allDay(try! DayRange(
        first: CivilDate(year: 2026, month: 12, day: 10)!,
        endExclusive: CivilDate(year: 2026, month: 12, day: 12)!
    ))
    let timed = EventTime.timed(try! TimedRange(
        start: Date(timeIntervalSince1970: 1_797_000_000),
        end: Date(timeIntervalSince1970: 1_797_003_600),
        zone: TimeZone(identifier: "Europe/Zurich")!
    ))

    @Test(arguments: [kinds[1], kinds[2]])
    func `focus time and out of office are busy and timed`(kind: EventKind) {
        #expect(kind.forcedAvailability == .busy)
        #expect(kind.accepts(timed))
        #expect(!kind.accepts(oneDay))
    }

    @Test func `working location is public and free on one day or a timed span`() {
        let kind = EventKind.workingLocation(.custom(label: "Cafe"))
        #expect(kind.forcedVisibility == .public)
        #expect(kind.forcedAvailability == .free)
        #expect(kind.accepts(timed) && kind.accepts(oneDay))
        #expect(!kind.accepts(twoDays))
    }

    @Test func `a birthday is private and free on exactly one all-day day`() {
        let kind = EventKind.birthday(Birthday(kind: .anniversary))
        #expect(kind.forcedVisibility == .private)
        #expect(kind.forcedAvailability == .free)
        #expect(kind.accepts(oneDay))
        #expect(!kind.accepts(twoDays) && !kind.accepts(timed))
        #expect(kind.editableFields == [.title, .time, .reminders, .appearance])
    }

    @Test(arguments: kinds)
    func `a forced field is never editable`(kind: EventKind) {
        if kind.forcedAvailability != nil { #expect(!kind.editableFields.contains(.availability)) }
        if kind.forcedVisibility != nil { #expect(!kind.editableFields.contains(.visibility)) }
    }

    @Test func `only standard events allow every field, and gmail events cannot be created`() {
        #expect(Self.kinds.filter { $0.editableFields == Set(EventField.allCases) }.map(\.name) == [.standard])
        #expect(Self.kinds.filter { !$0.canBeCreated }.map(\.name) == [.fromGmail])
        #expect(Self.kinds.filter(\.canMoveCalendars).map(\.name) == [.standard])
    }
}
