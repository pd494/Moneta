import Foundation

private let mailedFields: Set = ["subject", "body", "location", "start", "end", "isAllDay", "recurrence", "attendees", "isOnlineMeeting"]

struct OutlookEventBody {
    private(set) var fields: [String: JSON] = [:]
    private(set) var excluded: [Date] = []
    let current: OutlookEvent?

    init(_ google: [String: JSON], current: OutlookEvent?, dayZone: TimeZone) throws {
        self.current = current
        try refuseUnsupported(google)
        if let title = google["summary"] { fields["subject"] = .string(title.string ?? "") }
        if let text = google["description"] { fields["body"] = ["contentType": .string("text"), "content": .string(text.string ?? "")] }
        if let place = google["location"] { fields["location"] = ["displayName": .string(place.string ?? "")] }
        for side in ["start", "end"] {
            guard let time = google[side] else { continue }
            fields[side] = Self.time(time, dayZone: dayZone)
            fields["isAllDay"] = .bool(time["date"]?.string != nil)
        }
        try setRecurrence(google, dayZone: dayZone)
        setAvailability(google)
        if let visibility = google["visibility"]?.string {
            fields["sensitivity"] = .string(["private", "confidential"].contains(visibility) ? visibility : "normal")
        }
        if let seen = google["guestsCanSeeOtherGuests"] { fields["hideAttendees"] = .bool(seen == .bool(false)) }
        try setReminder(google["reminders"])
        if let guests = google["attendees"] { fields["attendees"] = .array(guests.list.filter { $0["organizer"] != .bool(true) }.map(Self.attendee)) }
        try setMeeting(google["conferenceData"])
        let kept = (current?.kept ?? KeptFields(nil)).merging(google)
        if kept != current?.kept ?? KeptFields(nil) { fields["singleValueExtendedProperties"] = try kept.property }
    }

    var json: JSON { .object(fields) }

    func requireNotice(_ notify: Notify) throws {
        let hasGuests = current?.hasGuests == true || fields["attendees"]?.list.isEmpty == false
        let mails = !mailedFields.isDisjoint(with: fields.keys) || !excluded.isEmpty
        guard notify == .none, hasGuests, current?.isOrganizer != false, mails else { return }
        throw Self.wouldMail
    }

    static let wouldMail = HTTPError(
        400, "Outlook always emails the guests about this change. Save it again and choose to notify them.", reason: "guestsWouldBeNotified", provider: "Outlook")

    static func unsupported(_ what: String) -> HTTPError {
        HTTPError(400, "\(what) not supported for Outlook", reason: "unsupported", provider: "Outlook")
    }

    mutating func replaceBody(_ body: JSON) { fields["body"] = body }

    mutating func setTransaction(_ id: String) { fields["transactionId"] = .string(id) }

    private func refuseUnsupported(_ google: [String: JSON]) throws {
        if google["attachments"]?.list.isEmpty == false { throw Self.unsupported("attaching a file is") }
        if google["guestsCanModify"] == .bool(true) { throw Self.unsupported("letting guests change the event is") }
        if google["guestsCanInviteOthers"] == .bool(false) { throw Self.unsupported("stopping guests from inviting others is") }
    }

    private mutating func setRecurrence(_ google: [String: JSON], dayZone: TimeZone) throws {
        let old = current?.placement
        let start = google["start"].flatMap { Self.placement($0, dayZone: dayZone) }
        guard let placement = start ?? old else { return }
        let saved = current?.recurrence
        var rules: [String]
        if let lines = google["recurrence"] {
            let lines = lines.list.compactMap(\.string)
            rules = lines.filter { $0.hasPrefix("RRULE:") }
            guard rules.count <= 1, lines.allSatisfy({ $0.hasPrefix("RRULE:") || $0.hasPrefix("EXDATE") }), !rules.isEmpty || lines.isEmpty else {
                throw Self.unsupported("a repeat with extra dates or several rules is")
            }
            excluded = RepeatRules.dateLines("EXDATE", in: lines, zone: placement.zone)
        } else if let saved, let old, start != nil {
            rules = [try saved.rule(placement: old)]
        } else {
            return
        }
        guard let rule = rules.first else {
            if saved != nil { fields["recurrence"] = .null }
            return
        }
        let next = try OutlookRecurrence(rule: rule, placement: placement)
        let unchanged = try saved.map { saved in
            try old.map { try saved.rule(placement: $0) } == next.rule(placement: placement)
                && saved.range["startDate"] == next.range["startDate"] && old?.zone.identifier == placement.zone.identifier && old?.allDay == placement.allDay
        }
        if unchanged != true { fields["recurrence"] = next.json }
    }

    private mutating func setAvailability(_ google: [String: JSON]) {
        let transparency = google["transparency"]?.string
        let wasFree = OutlookEvent.freeStates.contains(current?.raw["showAs"]?.string)
        let shown: String? = switch google["eventType"]?.string {
        case "outOfOffice": "oof"
        case "workingLocation": "workingElsewhere"
        default:
            if transparency == "transparent" {
                "free"
            } else if google["status"]?.string == "tentative" {
                "tentative"
            } else if transparency != nil, current == nil || wasFree {
                "busy"
            } else {
                nil
            }
        }
        if let shown { fields["showAs"] = .string(shown) }
    }

    private mutating func setReminder(_ reminders: JSON?) throws {
        guard let reminders, reminders != .null else { return }
        if reminders["useDefault"] == .bool(true) {
            guard current != nil else { return }
            fields["isReminderOn"] = .bool(true)
            fields["reminderMinutesBeforeStart"] = .number(Double(OutlookCalendar.defaultReminder))
            return
        }
        let overrides = reminders["overrides"]?.list ?? []
        guard overrides.count <= 1 else { throw Self.unsupported("more than one reminder is") }
        guard overrides.first?["method"]?.string != "email" else { throw Self.unsupported("an email reminder is") }
        fields["isReminderOn"] = .bool(!overrides.isEmpty)
        if let minutes = overrides.first?["minutes"] { fields["reminderMinutesBeforeStart"] = minutes }
    }

    private mutating func setMeeting(_ conference: JSON?) throws {
        guard let conference else { return }
        if conference == .null {
            if current?.isOnline == true { throw Self.unsupported("removing the meeting link is") }
        } else if current?.isOnline != true {
            fields["isOnlineMeeting"] = .bool(true)
            fields["onlineMeetingProvider"] = .string("teamsForBusiness")
        }
    }

    private static func attendee(_ guest: JSON) -> JSON {
        var address: [String: JSON] = [:]
        address["address"] = guest["email"]
        address["name"] = guest["displayName"]
        let type = if guest["resource"] == .bool(true) { "resource" } else if guest["optional"] == .bool(true) { "optional" } else { "required" }
        return ["emailAddress": .object(address), "type": .string(type)]
    }

    private static func placement(_ time: JSON, dayZone: TimeZone) -> Placement? {
        if let day = time["date"]?.string {
            return (try? Date(day + "T00:00:00Z", strategy: .iso8601)).map { wall in
                Placement(start: Placement(start: wall, zone: dayZone, allDay: true).instant(wall), zone: dayZone, allDay: true)
            }
        }
        guard let date = time["dateTime"]?.string.flatMap({ try? Date($0, strategy: .iso8601) }) else { return nil }
        return Placement(start: date, zone: time["timeZone"]?.string.flatMap(TimeZone.init(identifier:)) ?? .gmt, allDay: false)
    }

    private static func time(_ time: JSON, dayZone: TimeZone) -> JSON? {
        placement(time, dayZone: dayZone).map { place in
            ["dateTime": .string(String(place.wall(place.start).formatted(.iso8601).dropLast())), "timeZone": .string(OutlookZone.name(of: place.zone))]
        }
    }
}
