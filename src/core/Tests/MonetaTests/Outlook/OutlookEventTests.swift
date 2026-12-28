import Foundation
import Testing

@testable import Moneta

private let meeting = #"""
    {"id":"one","iCalUId":"uid-1","subject":"Plan","type":"singleInstance","webLink":"https://outlook.example.com/one","isAllDay":false,
    "body":{"contentType":"text","content":"Bring notes\r\n________________________________________________________________________________\r\nJoin"},
    "location":{"displayName":"Room 4"},"start":{"dateTime":"2027-03-15T13:00:00.0000000","timeZone":"UTC"},
    "end":{"dateTime":"2027-03-15T14:00:00.0000000","timeZone":"UTC"},"originalStartTimeZone":"Eastern Standard Time",
    "originalEndTimeZone":"Pacific Standard Time","showAs":"tentative","sensitivity":"confidential","isReminderOn":true,"reminderMinutesBeforeStart":10,
    "isOnlineMeeting":true,"onlineMeeting":{"joinUrl":"https://teams.example.com/join"},"isOrganizer":false,"hideAttendees":true,
    "responseStatus":{"response":"tentativelyAccepted"},"organizer":{"emailAddress":{"name":"Ana","address":"ana@example.com"}},
    "attendees":[{"type":"required","status":{"response":"none"},"emailAddress":{"name":"Me","address":"Me@example.com"}},
    {"type":"optional","status":{"response":"declined"},"emailAddress":{"address":"sam@example.com"}},
    {"type":"resource","status":{"response":"accepted"},"emailAddress":{"address":"room@example.com"}}]}
    """#

private func read(_ json: String, _ changes: [String: JSON] = [:]) throws -> Event {
    let raw = JSON.object(try decode([String: JSON].self, json).merging(changes) { $1 })
    return try Event(OutlookEvent(raw: raw, email: "me@example.com").google.fields)
}

private func written(_ google: [String: JSON], onto current: String? = nil, _ changes: [String: JSON] = [:]) throws -> OutlookEventBody {
    let raw = try current.map { JSON.object(try decode([String: JSON].self, $0).merging(changes) { $1 }) }
    return try OutlookEventBody(google, current: raw.map { OutlookEvent(raw: $0, email: "me@example.com") }, dayZone: newYork)
}

private let solo = #"""
    {"id":"solo","type":"singleInstance","subject":"Solo","start":{"dateTime":"2027-03-15T13:00:00.0000000","timeZone":"UTC"},
    "end":{"dateTime":"2027-03-15T14:00:00.0000000","timeZone":"UTC"},"originalStartTimeZone":"Eastern Standard Time","isOrganizer":true,"attendees":[]}
    """#

private let daily = #"""
    {"id":"series","type":"seriesMaster","subject":"Daily","start":{"dateTime":"2027-03-10T14:00:00.0000000","timeZone":"UTC"},
    "end":{"dateTime":"2027-03-10T14:30:00.0000000","timeZone":"UTC"},"originalStartTimeZone":"Eastern Standard Time","isOrganizer":true,
    "recurrence":{"pattern":{"type":"daily","interval":1,"month":0,"dayOfMonth":0,"firstDayOfWeek":"sunday","index":"first"},
    "range":{"type":"noEnd","startDate":"2027-03-10","endDate":"0001-01-01","recurrenceTimeZone":"Eastern Standard Time","numberOfOccurrences":0}}}
    """#

@Test func anOutlookMeetingReadsAsAGoogleEvent() throws {
    let event = try read(meeting)
    #expect(event.summary == "Plan")
    #expect(event.status == "tentative")
    #expect(event.description == "Bring notes")
    #expect(event.location == "Room 4")
    #expect(event.start.instant(in: .gmt) == at("2027-03-15 09:00", newYork))
    #expect(event.start.zone?.identifier == "America/New_York")
    #expect(event.end.zone?.identifier == "America/Los_Angeles")
    #expect(event.visibility == .confidential)
    #expect(event.reminders?.overrides?.map(\.minutes) == [10])
    #expect(event.videoLink == "https://teams.example.com/join")
    #expect(event.guestsCanSeeOtherGuests == false)
    #expect(event.organizer?.email == "ana@example.com")
    #expect(event.organizer?.me == false)
    #expect(event.myAnswer == .tentative)
    #expect(event.invited)
    #expect(event.attendees?.map(\.responseStatus) == [.tentative, .declined, .accepted])
    #expect(event.attendees?[1].optional == true)
    #expect(event.attendees?[2].resource == true)
}

@Test func anInvitationToAnAliasStillHasYourAnswer() throws {
    let event = try read(solo, ["isOrganizer": .bool(false), "responseStatus": ["response": .string("notResponded")]])
    #expect(event.myAnswer == .needsAction)
    #expect(try read(solo).attendees == nil)
}

@Test(arguments: [
    ("free", Event.Availability.free, nil), ("workingElsewhere", .free, nil), ("busy", nil, nil), ("oof", nil, Event.Kind.outOfOffice),
])
func showAsReadsAsAvailabilityAndKind(showAs: String, availability: Event.Availability?, kind: Event.Kind?) throws {
    let event = try read(solo, ["showAs": .string(showAs)])
    #expect(event.transparency == availability)
    #expect(event.eventType == kind)
}

@Test(arguments: [("00:00", "2027-07-05"), ("04:00", "2027-07-05")])
func anAllDayEventKeepsItsDayWhetherOutlookShiftsItsMidnightOrNot(clock: String, day: String) throws {
    let event = try read(solo, [
        "isAllDay": .bool(true), "start": ["dateTime": .string("2027-07-05T\(clock):00.0000000"), "timeZone": .string("UTC")],
        "end": ["dateTime": .string("2027-07-07T\(clock):00.0000000"), "timeZone": .string("UTC")],
    ])
    #expect(event.start.isDay)
    #expect(event.start.instant(in: newYork) == at(day, newYork))
    #expect(event.end.instant(in: newYork) == at("2027-07-07", newYork))
}

@Test func anExceptionNamesItsSeriesAndItsSlot() throws {
    let event = try read(solo, ["type": .string("exception"), "seriesMasterId": .string("series"), "originalStart": .string("2027-03-14T13:00:00Z")])
    #expect(event.recurringEventId == "series")
    #expect(event.originalStartTime?.instant(in: .gmt) == at("2027-03-14 09:00", newYork))
}

@Test func aCancelledOccurrenceKeepsTheClockOfItsSeriesAcrossDaylightSaving() throws {
    let series = OutlookEvent(raw: try decode(JSON.self, daily), email: "me@example.com")
    #expect(series.cancelledSlot("OID.series.2027-03-12") == at("2027-03-12 09:00", newYork))
    #expect(series.cancelledSlot("OID.series.2027-03-15") == at("2027-03-15 09:00", newYork))
    let cancelled = try Event(try #require(series.cancelled("OID.series.2027-03-15")).fields)
    #expect(cancelled.status == "cancelled")
    #expect(cancelled.recurringEventId == "series")
    #expect(cancelled.originalStartTime?.instant(in: .gmt) == at("2027-03-15 13:00", .gmt))
    #expect(try read(daily).recurrence == ["RRULE:FREQ=DAILY"])
}

@Test func timesAreWrittenAsTheWallClockOfAnOutlookZone() throws {
    let body = try written([
        "start": Event.Time.wire(at("2027-03-15 09:00", newYork), in: newYork), "end": Event.Time.wire(at("2027-03-15 10:00", newYork), in: newYork),
    ]).fields
    #expect(body["start"] == ["dateTime": .string("2027-03-15T09:00:00"), "timeZone": .string("Eastern Standard Time")])
    #expect(body["isAllDay"] == .bool(false))
    let day = try written(["start": ["date": .string("2027-07-05"), "dateTime": .null], "end": ["date": .string("2027-07-06"), "dateTime": .null]]).fields
    #expect(day["start"] == ["dateTime": .string("2027-07-05T00:00:00"), "timeZone": .string("Eastern Standard Time")])
    #expect(day["isAllDay"] == .bool(true))
}

@Test func theSecondPassOfARepeatedHourIsWrittenInUTC() throws {
    let second = at("2027-11-07 06:30", .gmt)
    #expect(try written(["start": Event.Time.wire(second, in: newYork)]).fields["start"] == ["dateTime": .string("2027-11-07T06:30:00"), "timeZone": .string("UTC")])
}

@Test func detailsAreWrittenInOutlookTerms() throws {
    let body = try written([
        "summary": .string("Plan"), "description": .null, "location": .string("Room"), "transparency": .string("transparent"), "visibility": .string("private"),
        "reminders": ["useDefault": .bool(false), "overrides": .array([["method": .string("popup"), "minutes": .number(30)]])],
        "guestsCanSeeOtherGuests": .bool(false), "conferenceData": Events.newMeet,
        "attendees": .array([["email": .string("sam@example.com"), "optional": .bool(true)], ["email": .string("me@example.com"), "organizer": .bool(true)]]),
    ]).fields
    #expect(body["body"] == ["contentType": .string("text"), "content": .string("")])
    #expect(body["showAs"] == .string("free"))
    #expect(body["sensitivity"] == .string("private"))
    #expect(body["isReminderOn"] == .bool(true))
    #expect(body["reminderMinutesBeforeStart"] == .number(30))
    #expect(body["hideAttendees"] == .bool(true))
    #expect(body["isOnlineMeeting"] == .bool(true))
    #expect(body["attendees"] == .array([["emailAddress": ["address": .string("sam@example.com")], "type": .string("optional")]]))
}

@Test(arguments: [
    ["attachments": JSON.array([["fileUrl": .string("https://example.com/file")]])], ["guestsCanModify": .bool(true)], ["guestsCanInviteOthers": .bool(false)],
    ["reminders": ["overrides": .array([["minutes": .number(5)], ["minutes": .number(10)]])]],
    ["reminders": ["overrides": .array([["method": .string("email"), "minutes": .number(5)]])]],
])
func detailsOutlookCannotKeepAreRefused(google: [String: JSON]) {
    #expect(throws: HTTPError.self) { try written(google) }
}

@Test func aMeetingLinkStaysAndTurningItOffIsRefused() throws {
    #expect(throws: HTTPError.self) { try written(["conferenceData": .null], onto: meeting) }
    #expect(try written(["conferenceData": Events.newMeet], onto: meeting).fields.isEmpty)
    #expect(try written(["conferenceData": .null], onto: solo).fields.isEmpty)
    let html = "<html><body>Old<div>" + String(repeating: "_", count: 80) + "</div><a href=\"https://teams.example.com/join\">Join</a></body></html>"
    let content = OutlookEvent.meetingBody("a < b\nc", keepingLinkOf: html)["content"]?.string ?? ""
    #expect(content.contains("a &lt; b<br>c"))
    #expect(content.contains("https://teams.example.com/join"))
    #expect(!content.contains("Old"))
}

@Test func theTodoLinkAndColorRoundTripAndOtherSharedFieldsStay() throws {
    let first = try written(["extendedProperties": ["shared": ["monetaTodo": .string("todo/1"), "monetaBlock": .string("1")]], "colorId": .string("9")])
    let property = try #require(first.fields["singleValueExtendedProperties"])
    let event = try read(solo, ["singleValueExtendedProperties": property])
    #expect(event.todo == "todo/1")
    #expect(event.colorId == "9")
    let done = try written(["extendedProperties": ["shared": ["monetaDone": .string("true"), "monetaBlock": .null]], "colorId": .null], onto: solo, ["singleValueExtendedProperties": property])
    let changed = try read(solo, ["singleValueExtendedProperties": try #require(done.fields["singleValueExtendedProperties"])])
    #expect(changed.extendedProperties == ["shared": ["monetaTodo": "todo/1", "monetaDone": "true"]])
    #expect(changed.colorId == nil)
    #expect(try written(["summary": .string("New")], onto: solo, ["singleValueExtendedProperties": property]).fields["singleValueExtendedProperties"] == nil)
    let filter = try KeptFields.filter(shared: "monetaTodo=todo/1").query
    #expect(filter.contains(#"contains(ep/value, '"monetaTodo":"todo/1"')"#))
    #expect(property[0]?["value"]?.string?.contains(#""monetaTodo":"todo/1""#) == true)
}

@Test func focusTimeIsKeptThoughOutlookHasNoSuchKind() throws {
    let property = try #require(try written(["eventType": .string("focusTime"), "focusTimeProperties": ["chatStatus": .string("doNotDisturb")]]).fields["singleValueExtendedProperties"])
    #expect(try read(solo, ["singleValueExtendedProperties": property]).eventType == .focusTime)
    #expect(try written(["eventType": .string("outOfOffice")]).fields["showAs"] == .string("oof"))
}

@Test func onlyChangesThatOutlookMailsNeedTheNoticeOfTheGuests() throws {
    let organized: [String: JSON] = ["isOrganizer": .bool(true)]
    #expect(throws: HTTPError.self) { try written(["summary": .string("New")], onto: meeting, organized).requireNotice(.none) }
    #expect(throws: HTTPError.self) { try written(["attendees": .array([["email": .string("sam@example.com")]])]).requireNotice(.none) }
    try written(["summary": .string("New")], onto: meeting, organized).requireNotice(.all)
    try written(["transparency": .string("transparent"), "colorId": .string("3")], onto: meeting, organized).requireNotice(.none)
    try written(["summary": .string("New")], onto: meeting).requireNotice(.none)
    try written(["summary": .string("New")], onto: solo).requireNotice(.none)
}

@Test func aSeriesIsOnlyGivenItsPatternAgainWhenThePatternOrItsFirstDayChanges() throws {
    let exdate = try written(["recurrence": .array([.string("RRULE:FREQ=DAILY"), .string("EXDATE:20270315T130000Z")])], onto: daily)
    #expect(exdate.fields.isEmpty)
    #expect(exdate.excluded == [at("2027-03-15 09:00", newYork)])
    let later = try written(["start": Event.Time.wire(at("2027-03-10 11:00", newYork), in: newYork)], onto: daily)
    #expect(later.fields["recurrence"] == nil)
    let nextDay = try written(["start": Event.Time.wire(at("2027-03-11 09:00", newYork), in: newYork)], onto: daily)
    #expect(nextDay.fields["recurrence"]?["range"]?["startDate"] == .string("2027-03-11"))
    let ended = try written(["recurrence": .array([.string("RRULE:FREQ=DAILY;COUNT=3")])], onto: daily)
    #expect(ended.fields["recurrence"]?["range"]?["numberOfOccurrences"] == .number(3))
    #expect(try written(["recurrence": .array([])], onto: daily).fields["recurrence"] == .null)
    #expect(throws: HTTPError.self) { try written(["recurrence": .array([.string("RDATE:20270401T130000Z")])], onto: daily) }
}
