import ArgumentParser
import Foundation
import Testing

@testable import Moneta
@testable import MonetaCLI

func text(_ json: JSON?) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(json), as: UTF8.self)
}

@Test func eventTypesWriteTheirOwnPropertyObject() throws {
    var focus = EventEdit()
    focus.kind = .focusTime
    focus.autoDecline = .declineAllConflictingInvitations
    focus.chatStatus = .doNotDisturb
    let focusFields = try focus.details(current: nil)
    #expect(focusFields["eventType"]?.string == "focusTime")
    #expect(try text(focusFields["focusTimeProperties"]) == #"{"autoDeclineMode":"declineAllConflictingInvitations","chatStatus":"doNotDisturb"}"#)

    var away = EventEdit()
    away.kind = .outOfOffice
    away.declineMessage = "Back Monday"
    #expect(try text(away.details(current: nil)["outOfOfficeProperties"]) == #"{"declineMessage":"Back Monday"}"#)

    var home = EventEdit()
    home.kind = .workingLocation
    home.workingLocation = .homeOffice
    #expect(try text(home.details(current: nil)["workingLocationProperties"]) == #"{"customLocation":null,"homeOffice":{},"officeLocation":null,"type":"homeOffice"}"#)
    home.workingLocation = .officeLocation
    home.workingLabel = "HQ"
    #expect(try text(home.details(current: nil)["workingLocationProperties"]) == #"{"customLocation":null,"homeOffice":null,"officeLocation":{"label":"HQ"},"type":"officeLocation"}"#)
}

func attachments(_ json: String, _ configure: (inout EventEdit) -> Void) throws -> [Event.Attachment] {
    let current = try decode(Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attachments":\#(json)}"#)
    var edit = EventEdit()
    configure(&edit)
    let stored = try edit.details(current: current)["attachments"]
    return try JSONDecoder().decode([Event.Attachment].self, from: JSONEncoder().encode(stored))
}

let stored =
    #"[{"fileUrl":"https://drive.google.com/file/d/AAA/view","title":"Plan","mimeType":"application/pdf","iconLink":"https://icon/a","fileId":"AAA"},"#
    + #"{"fileUrl":"https://drive.google.com/file/d/BBB/view?usp=drivesdk","title":"Notes","mimeType":"text/plain","iconLink":"https://icon/b","fileId":"BBB"}]"#

@Test func attachmentsMatchByDriveFileIdAndKeepEveryStoredField() throws {
    let added = try attachments(stored) { $0.attachments = ["https://drive.google.com/open?id=CCC", "https://drive.google.com/file/d/AAA/edit"] }
    #expect(added.map(\.fileId) == ["AAA", "BBB", nil])
    #expect(added[0].mimeType == "application/pdf" && added[0].iconLink == "https://icon/a" && added[0].title == "Plan")
    let removed = try attachments(stored) { $0.removeAttachments = ["https://drive.google.com/open?id=AAA", "https://drive.google.com/open?id=ZZZ"] }
    #expect(removed.count == 1 && removed[0].fileId == "BBB" && removed[0].title == "Notes")
}

func savedGuests(on current: Event?, _ configure: (inout EventEdit) -> Void) throws -> [Event.Attendee] {
    var edit = EventEdit()
    configure(&edit)
    return try JSONDecoder().decode([Event.Attendee].self, from: JSONEncoder().encode(edit.details(current: current)["attendees"]))
}

@Test func guestsAreAddedOnceInAnyCaseAndRemovedLeavingOthersAlone() throws {
    let current = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attendees":[{"email":"alice@example.com","responseStatus":"accepted"},{"email":"bob@example.com","optional":true}]}"#)
    let added = try savedGuests(on: current) { $0.guests = ["ALICE@EXAMPLE.COM", "bob@example.com"]; $0.optionalGuests = ["cat@example.com"] }
    #expect(added.map(\.email) == ["alice@example.com", "bob@example.com", "cat@example.com"])
    #expect(added.map { $0.optional == true } == [false, false, true])
    #expect(added[0].responseStatus == .accepted)
    #expect(try savedGuests(on: current) { $0.removeGuests = ["ALICE@Example.com", "nobody@example.com"] }.map(\.email) == ["bob@example.com"])
}

@Test func theFirstGuestAddsAMeetLinkOnlyWhenTheAccountAddsOneAutomatically() throws {
    func conference(_ fields: String = "", autoMeet: Bool, meet: Bool? = nil) throws -> JSON? {
        let current = try decode(Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}\#(fields)}"#)
        var edit = EventEdit()
        edit.guests = ["alice@example.com"]
        edit.meet = meet
        return try edit.details(current: current, autoMeet: autoMeet)["conferenceData"]
    }
    #expect(try conference(autoMeet: true)?["createRequest"] != nil)
    #expect(try conference(autoMeet: false) == nil)
    #expect(try conference(autoMeet: true, meet: false) == .null)
    #expect(try conference(#","attendees":[{"email":"bob@example.com"}]"#, autoMeet: true) == nil)
    let zoom = #","conferenceData":{"entryPoints":[{"entryPointType":"video","uri":"https://zoom.us/j/123"}]}"#
    #expect(try conference(zoom, autoMeet: true) == nil)
}

@Test func typeOptionsOnADefaultEventAreRefused() throws {
    var edit = EventEdit()
    edit.chatStatus = .doNotDisturb
    #expect(throws: HTTPError.self) { try edit.details(current: nil) }
}

@Test func aBirthdayIsAnAllDayPrivateYearlyFreeEventWithBirthdayProperties() throws {
    var birthday = EventEdit()
    birthday.title = "Sam's birthday"
    birthday.start = at("2034-06-09 15:30", newYork)
    birthday.kind = .birthday
    let edit = birthday.creating
    let fields = try edit.details(current: nil)
    #expect(fields["eventType"]?.string == "birthday")
    #expect(try text(fields["birthdayProperties"]) == #"{"type":"birthday"}"#)
    #expect(fields["transparency"]?.string == "transparent")
    #expect(fields["visibility"]?.string == "private")
    let times = try edit.times(current: nil, userZone: newYork, defaultLength: 60)
    #expect(times.start.wire["date"]?.string == "2034-06-09" && times.end.wire["date"]?.string == "2034-06-10")
    #expect(times.start.wire["dateTime"] == .null)
    #expect(times.recurrence == ["RRULE:FREQ=YEARLY"])
}

@Test func aFebruary29BirthdayRepeatsOnTheLastDayOfFebruary() throws {
    var birthday = EventEdit()
    birthday.start = at("2032-02-29 09:00", newYork)
    birthday.kind = .birthday
    let times = try birthday.creating.times(current: nil, userZone: newYork, defaultLength: 60)
    #expect(times.start.wire["date"]?.string == "2032-02-29")
    #expect(times.recurrence == ["RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1"])
}

@Test func aDuplicateKeepsGuestAddressesFlagsAndNamesButNotTheirAnswersOrNotes() throws {
    let source = try decode(
        [String: JSON].self,
        #"""
        {"id":"x","iCalUID":"u","summary":"Plan","recurringEventId":"r","originalStartTime":{"date":"2034-01-01"},
        "hangoutLink":"https://meet.google.com/a","conferenceData":{"conferenceId":"a"},"extendedProperties":{"shared":{"a":"b"}},
        "attendees":[{"email":"alice@example.com","displayName":"Alice","optional":true,"responseStatus":"accepted","comment":"yes",
        "self":true,"organizer":true,"additionalGuests":2},{"email":"bob@example.com","responseStatus":"declined"}]}
        """#)
    let body = Events.duplicated(source)
    for key in ["id", "iCalUID", "recurringEventId", "originalStartTime", "hangoutLink", "extendedProperties"] { #expect(body[key] == nil) }
    #expect(body["summary"]?.string == "Plan")
    #expect(try text(body["attendees"]) == #"[{"displayName":"Alice","email":"alice@example.com","optional":true},{"email":"bob@example.com"}]"#)
    #expect(try text(body["conferenceData"]).contains("hangoutsMeet") && !text(body["conferenceData"]).contains(#""conferenceId""#))
}

@Test func duplicatingAGmailEventDropsWhatGoogleRefusesOnInsert() throws {
    let source = try decode([String: JSON].self, #"{"id":"x","summary":"Flight","eventType":"fromGmail","endTimeUnspecified":true,"organizer":{"email":"a@example.com"},"start":{"dateTime":"2032-01-01T09:00:00Z"},"end":{"dateTime":"2032-01-01T10:00:00Z"}}"#)
    #expect(Events.duplicated(source).keys.sorted() == ["end", "start", "summary"])
    let focus = try decode([String: JSON].self, #"{"eventType":"focusTime","focusTimeProperties":{"chatStatus":"doNotDisturb"}}"#)
    #expect(Events.duplicated(focus).keys.sorted() == ["eventType", "focusTimeProperties"])
}

func repeatEdit(_ arguments: [String], starting day: String) async throws -> EventEdit {
    var edit = EventEdit()
    try await RepeatFields.parse(arguments).apply(to: &edit, start: at(day + " 09:00", losAngeles), in: losAngeles)
    return edit
}

@Test(arguments: [("2026-12-28", "MO"), ("2026-12-25", "FR"), ("2027-02-22", "MO"), ("2028-02-29", "TU")])
func lastWeekdayRepeatsOnADateInTheLastSevenDaysOfItsMonth(day: String, code: String) async throws {
    #expect(try await repeatEdit(["--repeat", "monthly-last-weekday"], starting: day).recurrence == ["RRULE:FREQ=MONTHLY;BYDAY=-1" + code])
}

@Test(arguments: ["2026-12-24", "2026-12-14", "2027-02-21", "2028-02-22"])
func lastWeekdayRefusesADateBeforeTheLastSevenDaysOfItsMonth(day: String) async throws {
    let error = try await #require(throws: ValidationError.self) { try await repeatEdit(["--repeat", "monthly-last-weekday"], starting: day) }
    #expect(error.message.contains("last 7 days"))
}

@Test(arguments: ["2031-03-10", "2031-03-10 5pm", "2031-03-10 11:59pm"])
func untilWithOrWithoutATimeEndsTheSeriesOnThatDay(until: String) async throws {
    #expect(try await repeatEdit(["--until", until], starting: "2031-03-03").until == at("2031-03-11", losAngeles))
}

@Test func onTrimsAndUppercasesEachDay() async throws {
    #expect(try await repeatEdit(["--on", "mo, We ,-1fr,+2SU"], starting: "2031-03-03").days == ["MO", "WE", "-1FR", "+2SU"])
}

@Test(arguments: [("monday", "monday"), ("MO,XX", "XX"), ("MO, 0TU", "0TU"), ("54MO", "54MO"), ("1.5MO", "1.5MO")])
func onRefusesAnEntryThatIsNotADayCode(text: String, bad: String) async throws {
    let error = try await #require(throws: ValidationError.self) { try await repeatEdit(["--on", text], starting: "2031-03-03") }
    #expect(error.message.contains("\"\(bad)\""))
}

@Test func aDeletedInstanceListsItsSeriesIdSoTheWholeSeriesCanBeRestored() throws {
    let instance = try decode(
        Event.self,
        #"{"id":"s_20320914T160000Z","status":"cancelled","summary":"Plan","recurringEventId":"s","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(instance.line(in: newYork).hasSuffix("Plan (cancelled series s)"))
    let single = try decode(Event.self, #"{"id":"x","status":"cancelled","summary":"Plan","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(single.line(in: newYork).hasSuffix("Plan (cancelled)"))
}

@Test func notesReadAsPlainText() throws {
    let cases = [
        ("<p>One</p><b>Two</b> &amp; three<br>four<BR />five", "One\nTwo & three\nfour\nfive"), ("a < b <> c", "a < b <> c"),
        ("  plain  ", "plain"), ("<ul><li>one</li><li>two</li></ul>", "one\ntwo"), ("&lt;b&gt;", "<b>"), ("", ""),
        ("Ask <Jo> about <b>it</b>", "Ask <Jo> about it"), (#"<a href="https://x.com/doc?a=1&amp;b=2" target="_blank">Agenda</a> first"#, "Agenda (https://x.com/doc?a=1&b=2) first"),
        (#"See <a href="https://x.com/">https://x.com/</a>, <a href='https://y.com/'>y.com</a>"#, "See https://x.com/, y.com"),
        (#"<A HREF="mailto:sam@example.com"><span>sam@example.com</span></A>"#, "sam@example.com"),
    ]
    for (html, text) in cases {
        let event = try Event(["id": .string("x"), "description": .string(html), "start": ["date": .string("2027-01-01")], "end": ["date": .string("2027-01-02")]])
        #expect(event.notes == text)
    }
}
