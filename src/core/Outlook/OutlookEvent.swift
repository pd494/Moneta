import Foundation

private let answers: [String: Event.Response] = [
    "none": .needsAction, "notResponded": .needsAction, "tentativelyAccepted": .tentative, "accepted": .accepted, "declined": .declined, "organizer": .accepted,
]

struct OutlookEvent {
    static let exceptionFields = [
        "subject", "body", "start", "end", "isAllDay", "originalStart", "originalStartTimeZone", "originalEndTimeZone", "seriesMasterId", "occurrenceId",
        "type", "showAs", "sensitivity", "isReminderOn", "reminderMinutesBeforeStart", "location", "attendees", "organizer", "isOrganizer",
        "responseStatus", "isCancelled", "hideAttendees", "isOnlineMeeting", "onlineMeeting", "webLink", "iCalUId",
    ]

    let raw: JSON
    let email: String

    var isMaster: Bool { raw["type"]?.string == "seriesMaster" }
    var isAllDay: Bool { raw["isAllDay"] == .bool(true) }
    var isOrganizer: Bool { raw["isOrganizer"] != .bool(false) }
    var hasGuests: Bool { raw["attendees"]?.list.isEmpty == false }
    var isOnline: Bool { raw["isOnlineMeeting"] == .bool(true) }
    var isCancelled: Bool { raw["isCancelled"] == .bool(true) }
    var kept: KeptFields { KeptFields(raw) }
    var recurrence: OutlookRecurrence? { OutlookRecurrence(raw["recurrence"]) }

    var zone: TimeZone { recurrence?.zone ?? OutlookZone.zone(named: raw["originalStartTimeZone"]?.string) ?? .gmt }

    var placement: Placement? {
        Self.instant(raw["start"]).map { Placement(start: dayStart(of: $0) ?? $0, zone: zone, allDay: isAllDay) }
    }

    var slot: Date? {
        guard let original = raw["originalStart"]?.string.flatMap(Self.utc) ?? Self.instant(raw["start"]) else { return nil }
        return dayStart(of: original) ?? original
    }

    static let freeStates: Set<String?> = ["free", "workingElsewhere"]

    var cancelledSlots: [Date] { cancelledOccurrences.compactMap(cancelledSlot) }

    func cancelledSlot(_ occurrence: String) -> Date? {
        guard let placement, let day = Self.utc(occurrence.suffix(10) + "T00:00:00") else { return nil }
        let start = placement.wall(placement.start)
        return placement.instant(day + start.timeIntervalSince(Calendar.gregorian(.gmt).startOfDay(for: start)))
    }

    var cancelledOccurrences: [String] { (raw["cancelledOccurrences"]?.list ?? []).compactMap(\.string) }

    func cancelled(_ occurrence: String) -> JSON? {
        guard let id = raw["id"], let slot = cancelledSlot(occurrence) else { return nil }
        var fields: [String: JSON] = ["id": .string(occurrence), "status": .string("cancelled"), "recurringEventId": id, "originalStartTime": time(slot)]
        fields["iCalUID"] = raw["iCalUId"]
        return .object(fields)
    }

    var google: JSON {
        get throws {
            var event: [String: JSON] = [:]
            event["id"] = raw["id"]
            event["iCalUID"] = raw["iCalUId"]
            event["htmlLink"] = raw["webLink"]
            let showAs = raw["showAs"]?.string
            let status = if isCancelled { "cancelled" } else if showAs == "tentative" { "tentative" } else { "confirmed" }
            event["status"] = .string(status)
            event["summary"] = raw["subject"]?.filled.map(JSON.string)
            event["location"] = raw["location"]?["displayName"]?.filled.map(JSON.string)
            event["description"] = description.map(JSON.string)
            event["start"] = Self.instant(raw["start"]).map { time($0) }
            event["end"] = Self.instant(raw["end"]).map { time($0, zone: OutlookZone.zone(named: raw["originalEndTimeZone"]?.string) ?? zone) }
            if let recurrence, let placement { event["recurrence"] = .array([.string(try recurrence.rule(placement: placement))]) }
            if let series = raw["seriesMasterId"]?.filled {
                event["recurringEventId"] = .string(series)
                event["originalStartTime"] = slot.map { time($0) }
            }
            event["organizer"] = organizer
            event["attendees"] = attendees
            if raw["hideAttendees"] == .bool(true) { event["guestsCanSeeOtherGuests"] = .bool(false) }
            if Self.freeStates.contains(showAs) { event["transparency"] = .string("transparent") }
            if showAs == "oof" { event["eventType"] = .string("outOfOffice") }
            switch raw["sensitivity"]?.string {
            case "private", "personal": event["visibility"] = .string("private")
            case "confidential": event["visibility"] = .string("confidential")
            default: break
            }
            let minutes = raw["isReminderOn"] == .bool(true) ? raw["reminderMinutesBeforeStart"] : nil
            event["reminders"] = ["useDefault": .bool(false), "overrides": .array(minutes.map { [["method": .string("popup"), "minutes": $0]] } ?? [])]
            if let link = raw["onlineMeeting"]?["joinUrl"]?.filled {
                event["hangoutLink"] = .string(link)
                event["conferenceData"] = ["entryPoints": .array([["entryPointType": .string("video"), "uri": .string(link)]])]
            }
            return .object(event.merging(kept.google) { $1 })
        }
    }

    private var description: String? {
        guard let text = raw["body"]?["content"]?.string else { return nil }
        let mine = isOnline ? String(text[..<(Self.meetingStart(in: text) ?? text.endIndex)]) : text
        let trimmed = mine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func meetingBody(_ text: String, keepingLinkOf html: String) -> JSON {
        let escaped = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: "<br>")
        return ["contentType": .string("html"), "content": .string("<html><body><div>\(escaped)</div><br>\(html[(meetingStart(in: html) ?? html.startIndex)...])")]
    }

    private static func meetingStart(in text: String) -> String.Index? { text.firstRange(of: /_{30,}/)?.lowerBound }

    private var organizer: JSON? {
        guard let address = raw["organizer"]?["emailAddress"], let mail = address["address"]?.filled else { return nil }
        var fields: [String: JSON] = ["email": .string(mail), "self": .bool(isOrganizer)]
        fields["displayName"] = address["name"]?.filled.map(JSON.string)
        return .object(fields)
    }

    private var attendees: JSON? {
        let myAnswer = raw["responseStatus"]?["response"]?.string.flatMap { answers[$0] }
        var guests: [JSON] = []
        var foundMe = isOrganizer
        for attendee in raw["attendees"]?.list ?? [] {
            guard let mail = attendee["emailAddress"]?["address"]?.filled else { continue }
            let me = !isOrganizer && mail.caseInsensitiveCompare(email) == .orderedSame
            foundMe = foundMe || me
            let answer = me ? myAnswer : attendee["status"]?["response"]?.string.flatMap { answers[$0] }
            var guest: [String: JSON] = ["email": .string(mail), "responseStatus": .string((answer ?? .needsAction).rawValue)]
            guest["displayName"] = attendee["emailAddress"]?["name"]?.filled.map(JSON.string)
            if attendee["type"]?.string == "optional" { guest["optional"] = .bool(true) }
            if attendee["type"]?.string == "resource" { guest["resource"] = .bool(true) }
            if me { guest["self"] = .bool(true) }
            guests.append(.object(guest))
        }
        if !foundMe { guests.append(["email": .string(email), "self": .bool(true), "responseStatus": .string((myAnswer ?? .needsAction).rawValue)]) }
        return guests.isEmpty ? nil : .array(guests)
    }

    private func dayStart(of date: Date) -> Date? {
        isAllDay ? Calendar.gregorian(zone).date(from: day(date)) : nil
    }

    private func day(_ date: Date) -> DateComponents {
        let utc = Calendar.gregorian(.gmt)
        let calendar = utc.startOfDay(for: date) == date ? utc : Calendar.gregorian(zone)
        return calendar.dateComponents([.year, .month, .day], from: date)
    }

    private func time(_ date: Date, zone other: TimeZone? = nil) -> JSON {
        if isAllDay { return ["date": .string(day(date).text)] }
        return ["dateTime": .string(date.formatted(.iso8601)), "timeZone": .string((other ?? zone).identifier)]
    }

    static func instant(_ time: JSON?) -> Date? {
        guard let wall = time?["dateTime"]?.string.flatMap(utc) else { return nil }
        let zone = OutlookZone.zone(named: time?["timeZone"]?.string) ?? .gmt
        return Placement(start: wall, zone: zone, allDay: false).instant(wall)
    }

    private static func utc(_ text: some StringProtocol) -> Date? {
        try? Date(text.prefix(19) + "Z", strategy: .iso8601)
    }
}

struct KeptFields: Equatable {
    static let id = "String {5b0d2f6e-6c0a-4b7e-9a57-3f1c8e2d4a90} Name MonetaFields"
    static let expand = "singleValueExtendedProperties($filter=id eq '\(id)')"
    private static let names: Set = ["colorId", "focusTimeProperties", "outOfOfficeProperties", "workingLocationProperties"]

    private(set) var values: [String: JSON]

    init(_ raw: JSON?) {
        let property = raw?["singleValueExtendedProperties"]?.list.first { $0["id"]?.string?.lowercased() == Self.id.lowercased() }
        values = property?["value"]?.string.flatMap { try? JSONDecoder().decode([String: JSON].self, from: Data($0.utf8)) } ?? [:]
    }

    var shared: [String: JSON] { values["shared"]?.fields ?? [:] }

    var google: [String: JSON] {
        var fields = values
        fields["shared"] = nil
        if !shared.isEmpty { fields["extendedProperties"] = ["shared": .object(shared)] }
        return fields
    }

    var property: JSON {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return .array([["id": .string(Self.id), "value": .string(String(decoding: try encoder.encode(values), as: UTF8.self))]])
        }
    }

    func merging(_ fields: [String: JSON]) -> KeptFields {
        var merged = self
        for (name, value) in fields where Self.names.contains(name) { merged.values[name] = value == .null ? nil : value }
        if let kind = fields["eventType"] {
            merged.values["eventType"] = ["focusTime", "workingLocation", "birthday"].contains(kind.string) ? kind : nil
        }
        if let properties = fields["extendedProperties"] {
            var shared = properties == .null ? [:] : shared
            for (name, value) in properties["shared"]?.fields ?? [:] { shared[name] = value == .null ? nil : value }
            merged.values["shared"] = shared.isEmpty ? nil : .object(shared)
        }
        return merged
    }

    static func filter(shared pair: String) throws -> (name: String, value: String, query: String) {
        let sides = pair.split(separator: "=", maxSplits: 1).map(String.init)
        guard sides.count == 2 else { throw HTTPError(400, "cannot search for \(pair)") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let text = String(decoding: try encoder.encode([sides[0]: sides[1]]), as: UTF8.self).dropFirst().dropLast()
        let quoted = text.replacingOccurrences(of: "'", with: "''")
        return (sides[0], sides[1], "singleValueExtendedProperties/Any(ep: ep/id eq '\(id)' and contains(ep/value, '\(quoted)'))")
    }
}
