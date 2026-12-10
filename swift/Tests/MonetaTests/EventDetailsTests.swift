import Foundation
import Testing

@testable import Moneta
@testable import MonetaCLI

func text(_ json: JSON?) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return String(decoding: try encoder.encode(json), as: UTF8.self)
}

@Test func guestsMergeByAddressIgnoringCaseAndKeepTheirAnswers() throws {
    let current = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attendees":[{"email":"alice@example.com","responseStatus":"accepted"},{"email":"bob@example.com","responseStatus":"declined"}]}"#
    )
    var edit = EventEdit()
    edit.guests = ["ALICE@example.com", "carol@example.com"]
    edit.optionalGuests = ["dave@example.com"]
    edit.removeGuests = ["Bob@Example.com", "nobody@example.com"]
    let fields = try details(of: edit, current: current)
    let guests = try JSONDecoder().decode([Event.Attendee].self, from: JSONEncoder().encode(fields["attendees"]))
    #expect(guests.map(\.email) == ["alice@example.com", "carol@example.com", "dave@example.com"])
    #expect(guests[0].responseStatus == .accepted)
    #expect(guests[2].optional == true)
}

@Test func anEditWithoutGuestOptionsLeavesTheGuestListOut() throws {
    var edit = EventEdit()
    edit.colorId = "5"
    let fields = try details(of: edit, current: nil)
    #expect(fields["attendees"] == nil && fields["attachments"] == nil && fields["conferenceData"] == nil)
    #expect(fields["colorId"]?.string == "5")
}

@Test func meetAsksForOneConferenceOnlyWhenThereIsNone() throws {
    var edit = EventEdit()
    edit.meet = true
    #expect(try text(details(of: edit, current: nil)["conferenceData"]).contains("hangoutsMeet"))
    let current = try decode(
        Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"hangoutLink":"https://meet.google.com/aaa-bbbb-ccc"}"#)
    #expect(try details(of: edit, current: current)["conferenceData"] == nil)
    edit.meet = false
    #expect(try text(details(of: edit, current: current)["conferenceData"]) == "null")
}

@Test func eventTypesWriteTheirOwnPropertyObject() throws {
    var focus = EventEdit()
    focus.kind = .focusTime
    focus.autoDecline = .declineAllConflictingInvitations
    focus.chatStatus = .doNotDisturb
    let focusFields = try details(of: focus, current: nil)
    #expect(focusFields["eventType"]?.string == "focusTime")
    #expect(try text(focusFields["focusTimeProperties"]) == #"{"autoDeclineMode":"declineAllConflictingInvitations","chatStatus":"doNotDisturb"}"#)

    var away = EventEdit()
    away.kind = .outOfOffice
    away.declineMessage = "Back Monday"
    #expect(try text(details(of: away, current: nil)["outOfOfficeProperties"]) == #"{"declineMessage":"Back Monday"}"#)

    var home = EventEdit()
    home.kind = .workingLocation
    home.workingLocation = .homeOffice
    #expect(try text(details(of: home, current: nil)["workingLocationProperties"]) == #"{"customLocation":null,"homeOffice":{},"officeLocation":null,"type":"homeOffice"}"#)
    home.workingLocation = .officeLocation
    home.workingLabel = "HQ"
    #expect(try text(details(of: home, current: nil)["workingLocationProperties"]) == #"{"customLocation":null,"homeOffice":null,"officeLocation":{"label":"HQ"},"type":"officeLocation"}"#)
}

@Test func remindersClearTheOverridesWhenTheyUseTheDefault() throws {
    var edit = EventEdit()
    edit.reminders = Event.Reminders(useDefault: true)
    #expect(try text(details(of: edit, current: nil)["reminders"]) == #"{"overrides":null,"useDefault":true}"#)
    edit.reminders = Event.Reminders(useDefault: false, overrides: [])
    #expect(try text(details(of: edit, current: nil)["reminders"]) == #"{"overrides":[],"useDefault":false}"#)
}

func attachments(_ json: String, _ configure: (inout EventEdit) -> Void) throws -> [Event.Attachment] {
    let current = try decode(Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attachments":\#(json)}"#)
    var edit = EventEdit()
    configure(&edit)
    let stored = try details(of: edit, current: current)["attachments"]
    return try JSONDecoder().decode([Event.Attachment].self, from: JSONEncoder().encode(stored))
}

let stored =
    #"[{"fileUrl":"https://drive.google.com/file/d/AAA/view","title":"Plan","mimeType":"application/pdf","iconLink":"https://icon/a","fileId":"AAA"},"#
    + #"{"fileUrl":"https://drive.google.com/file/d/BBB/view?usp=drivesdk","title":"Notes","mimeType":"text/plain","iconLink":"https://icon/b","fileId":"BBB"}]"#

@Test func attachmentsKeepEveryStoredFieldWhenOthersAreAddedOrRemoved() throws {
    let added = try attachments(stored) { $0.attachments = ["https://drive.google.com/open?id=CCC"] }
    #expect(added.map(\.fileId) == ["AAA", "BBB", nil])
    #expect(added[0].mimeType == "application/pdf" && added[0].iconLink == "https://icon/a" && added[0].title == "Plan")
    #expect(added[1].fileUrl == "https://drive.google.com/file/d/BBB/view?usp=drivesdk" && added[1].mimeType == "text/plain")

    let removed = try attachments(stored) { $0.removeAttachments = ["https://drive.google.com/file/d/AAA/view"] }
    #expect(removed.count == 1 && removed[0].fileId == "BBB" && removed[0].iconLink == "https://icon/b" && removed[0].title == "Notes")
}

@Test func attachmentsMatchByDriveFileIdInAnyLinkForm() throws {
    for url in ["https://drive.google.com/open?id=AAA", "https://drive.google.com/file/d/AAA/edit", "https://drive.google.com/file/d/AAA/view?usp=sharing"] {
        let removed = try attachments(stored) { $0.removeAttachments = [url] }
        #expect(removed.map(\.fileId) == ["BBB"])
        let again = try attachments(stored) { $0.attachments = [url] }
        #expect(again.map(\.fileId) == ["AAA", "BBB"])
    }
    let unknown = try attachments(stored) { $0.removeAttachments = ["https://drive.google.com/open?id=ZZZ"] }
    #expect(unknown.map(\.fileId) == ["AAA", "BBB"])
}

@Test func changingTheWorkingLocationKindClearsTheOtherKinds() throws {
    let current = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"eventType":"workingLocation","workingLocationProperties":{"type":"officeLocation","officeLocation":{"label":"HQ"}}}"#
    )
    var edit = EventEdit()
    edit.workingLocation = .customLocation
    edit.workingLabel = "Cafe"
    #expect(
        try text(details(of: edit, current: current)["workingLocationProperties"])
            == #"{"customLocation":{"label":"Cafe"},"homeOffice":null,"officeLocation":null,"type":"customLocation"}"#)
    edit.workingLocation = .homeOffice
    edit.workingLabel = nil
    #expect(
        try text(details(of: edit, current: current)["workingLocationProperties"])
            == #"{"customLocation":null,"homeOffice":{},"officeLocation":null,"type":"homeOffice"}"#)
}

@Test func showPrintsGuestNamesAndExtraGuestsAndKeepsEveryRecordOnOneLine() throws {
    let event = try decode(
        Event.self,
        #"""
        {"id":"x","summary":"Plan\nreview","location":"Room\r\n4","description":"a\nb","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},
        "attendees":[{"email":"a@example.com","displayName":"Alice\tA","additionalGuests":2,"comment":"yes\nsure"},{"email":"b@example.com"}],
        "attachments":[{"fileUrl":"https://drive.google.com/file/d/AAA/view","title":""},{"fileUrl":"https://drive.google.com/file/d/BBB/view"}]}
        """#
    )
    let lines = event.lines(in: newYork)
    #expect(lines.allSatisfy { !$0.contains("\n") && !$0.contains("\r") })
    #expect(lines.contains("title\tPlan\\nreview"))
    #expect(lines.contains("guest\ta@example.com\t-\t+2\tAlice\\tA\tyes\\nsure"))
    #expect(lines.contains("guest\tb@example.com\t-\t-\t-\t"))
    #expect(lines.contains("attachment\thttps://drive.google.com/file/d/AAA/view\t-"))
    #expect(event.line(in: newYork).hasSuffix("Plan\\nreview"))
}
