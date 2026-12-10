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

@Test func notifyNamesTheUpdatesValueGoogleExpects() {
    #expect([Notify.all, .external, .none].map(\.updates) == ["all", "externalOnly", "none"])
    #expect(EventEdit().notify == .none)
}

@Test func addingGuestsAddsMeetOnlyWhenTheSettingIsOnAndNoVideoLinkExists() throws {
    var edit = EventEdit()
    edit.guests = ["a@example.com"]
    #expect(try details(of: edit, current: nil, autoMeet: true)["conferenceData"] != nil)
    #expect(try details(of: edit, current: nil, autoMeet: false)["conferenceData"] == nil)
    edit.meet = false
    #expect(try text(details(of: edit, current: nil, autoMeet: true)["conferenceData"]) == "null")
    edit.meet = nil
    let zoom = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"conferenceData":{"entryPoints":[{"entryPointType":"video","uri":"https://zoom.us/j/1"}]}}"#)
    #expect(try details(of: edit, current: zoom, autoMeet: true)["conferenceData"] == nil)
    let guested = try decode(
        Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attendees":[{"email":"alice@example.com"}]}"#)
    edit.guests = []
    edit.optionalGuests = ["alice@example.com"]
    #expect(try details(of: edit, current: guested, autoMeet: true)["conferenceData"] == nil)
    edit.guests = ["bob@example.com"]
    #expect(try details(of: edit, current: guested, autoMeet: true)["conferenceData"] == nil)
}

@Test func theVideoLinkIsMeetOrTheFirstVideoEntryPoint() throws {
    let meet = try decode(Event.self, #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"hangoutLink":"https://meet.google.com/a"}"#)
    #expect(meet.videoLink == "https://meet.google.com/a")
    let teams = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"conferenceData":{"entryPoints":[{"entryPointType":"phone","uri":"tel:+1"},{"entryPointType":"video","uri":"https://teams.microsoft.com/l/1"}]}}"#
    )
    #expect(teams.videoLink == "https://teams.microsoft.com/l/1")
    #expect(teams.lines(in: newYork).contains("video\thttps://teams.microsoft.com/l/1"))
    #expect(try event(#"{"date":"2034-01-01"}"#, #"{"date":"2034-01-02"}"#).videoLink == nil)
}

@Test func declinedMeansYouAreAGuestWhoDeclined() throws {
    let declined = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attendees":[{"email":"a@example.com","self":true,"responseStatus":"declined"}]}"#)
    let other = try decode(
        Event.self,
        #"{"id":"x","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"},"attendees":[{"email":"a@example.com","responseStatus":"declined"},{"email":"b@example.com","self":true,"responseStatus":"accepted"}]}"#
    )
    #expect(declined.declined && !other.declined)
}

@Test func aBirthdayIsAnAllDayPrivateYearlyFreeEventWithBirthdayProperties() throws {
    var birthday = EventEdit()
    birthday.title = "Sam's birthday"
    birthday.start = at("2034-06-09 15:30", newYork)
    birthday.kind = .birthday
    let edit = creating(birthday)
    let fields = try details(of: edit, current: nil)
    #expect(fields["eventType"]?.string == "birthday")
    #expect(try text(fields["birthdayProperties"]) == #"{"type":"birthday"}"#)
    #expect(fields["transparency"]?.string == "transparent")
    #expect(fields["visibility"]?.string == "private")
    let times = try times(of: edit, current: nil, userZone: newYork, defaultLength: 60)
    #expect(times.start["date"]?.string == "2034-06-09" && times.end["date"]?.string == "2034-06-10")
    #expect(times.start["dateTime"] == .null)
    #expect(times.recurrence == ["RRULE:FREQ=YEARLY"])
}

@Test func aFebruary29BirthdayRepeatsOnTheLastDayOfFebruary() throws {
    var birthday = EventEdit()
    birthday.start = at("2032-02-29 09:00", newYork)
    birthday.kind = .birthday
    let times = try times(of: creating(birthday), current: nil, userZone: newYork, defaultLength: 60)
    #expect(times.start["date"]?.string == "2032-02-29")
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
    let body = duplicated(source)
    for key in ["id", "iCalUID", "recurringEventId", "originalStartTime", "hangoutLink", "extendedProperties"] { #expect(body[key] == nil) }
    #expect(body["summary"]?.string == "Plan")
    #expect(try text(body["attendees"]) == #"[{"displayName":"Alice","email":"alice@example.com","optional":true},{"email":"bob@example.com"}]"#)
    #expect(try text(body["conferenceData"]).contains("hangoutsMeet") && !text(body["conferenceData"]).contains(#""conferenceId""#))
}

@Test func aDuplicateOfAnEventWithoutMeetAsksForNoMeet() throws {
    let source = try decode([String: JSON].self, #"{"id":"x","summary":"Plan","conferenceData":{"entryPoints":[{"entryPointType":"video","uri":"https://zoom.us/j/1"}]}}"#)
    #expect(duplicated(source)["conferenceData"] == nil)
}

@Test func duplicatingAGmailEventDropsWhatGoogleRefusesOnInsert() throws {
    let source = try decode([String: JSON].self, #"{"id":"x","summary":"Flight","eventType":"fromGmail","endTimeUnspecified":true,"organizer":{"email":"a@example.com"},"start":{"dateTime":"2032-01-01T09:00:00Z"},"end":{"dateTime":"2032-01-01T10:00:00Z"}}"#)
    #expect(duplicated(source).keys.sorted() == ["end", "start", "summary"])
    let focus = try decode([String: JSON].self, #"{"eventType":"focusTime","focusTimeProperties":{"chatStatus":"doNotDisturb"}}"#)
    #expect(duplicated(focus).keys.sorted() == ["eventType", "focusTimeProperties"])
}

func repeatEdit(_ arguments: [String], starting day: String) throws -> EventEdit {
    var edit = EventEdit()
    try RepeatFields.parse(arguments).apply(to: &edit, start: at(day + " 09:00", losAngeles), in: losAngeles)
    return edit
}

@Test(arguments: [("2026-12-28", "MO"), ("2026-12-25", "FR"), ("2027-02-22", "MO"), ("2028-02-29", "TU")])
func lastWeekdayRepeatsOnADateInTheLastSevenDaysOfItsMonth(day: String, code: String) throws {
    #expect(try repeatEdit(["--repeat", "monthly-last-weekday"], starting: day).recurrence == ["RRULE:FREQ=MONTHLY;BYDAY=-1" + code])
}

@Test(arguments: ["2026-12-24", "2026-12-14", "2027-02-21", "2028-02-22"])
func lastWeekdayRefusesADateBeforeTheLastSevenDaysOfItsMonth(day: String) throws {
    let error = try #require(throws: ValidationError.self) { try repeatEdit(["--repeat", "monthly-last-weekday"], starting: day) }
    #expect(error.message.contains("last 7 days"))
}

@Test func aDeletedInstanceListsItsSeriesIdSoTheWholeSeriesCanBeRestored() throws {
    let instance = try decode(
        Event.self,
        #"{"id":"s_20320914T160000Z","status":"cancelled","summary":"Plan","recurringEventId":"s","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(instance.line(in: newYork).hasSuffix("Plan (cancelled series s)"))
    let single = try decode(Event.self, #"{"id":"x","status":"cancelled","summary":"Plan","start":{"date":"2034-01-01"},"end":{"date":"2034-01-02"}}"#)
    #expect(single.line(in: newYork).hasSuffix("Plan (cancelled)"))
}
