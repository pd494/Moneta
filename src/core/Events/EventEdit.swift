import Foundation

public enum Notify: String, Codable, Sendable {
    case all, external, none

    var updates: String { self == .external ? "externalOnly" : rawValue }
}

public struct EventEdit: Codable, Sendable {
    public var id: String?
    public var title: String?
    public var description: String?
    public var location: String?
    public var start: Date?
    public var end: Date?
    package var length: Int?
    public var allDay: Bool?
    package var keepEnd = false
    public var displayZone: TimeZone?
    public var startZone: TimeZone?
    public var endZone: TimeZone?
    public var calendar: String?
    public var recurrence: [String]?
    public var ends: RepeatEnd?
    package var every: Int?
    package var days: [String]?
    package var until: Date?
    package var count: Int?
    package var anchor: Date?
    package var excluding: [Date] = []
    public var guests: [String] = []
    public var optionalGuests: [String] = []
    public var removeGuests: [String] = []
    public var guestsCanModify: Bool?
    public var guestsCanInviteOthers: Bool?
    public var guestsCanSeeOtherGuests: Bool?
    public var meet: Bool?
    public var zoom: Bool?
    package var attachments: [String] = []
    package var removeAttachments: [String] = []
    public var reminders: Event.Reminders?
    public var colorId: String?
    public var visibility: Event.Visibility?
    public var availability: Event.Availability?
    public var kind: Event.Kind?
    public var autoDecline: Event.AutoDecline?
    package var declineMessage: String?
    package var chatStatus: Event.ChatStatus?
    package var workingLocation: Event.WorkingPlace?
    package var workingLabel: String?
    package var properties: [String: String]?
    public var notify = Notify.none

    public init() {}

    public mutating func setTimes(
        start: Date, end: Date, allDay: Bool, from original: (start: Date, end: Date, allDay: Bool)?, zone: TimeZone
    ) {
        let typeChanged = original?.allDay != allDay
        if typeChanged { self.allDay = allDay }
        if typeChanged || original?.start != start {
            self.start = allDay ? Calendar.gregorian(zone).startOfDay(for: start) : start
            if allDay || original?.allDay == true { startZone = zone }
        }
        if typeChanged || original?.end != end {
            self.end = end
            if allDay { startZone = zone }
        }
        keepEnd = self.start != nil && self.end == nil
    }

    public mutating func invite(_ addresses: [String], optional: [String] = []) {
        (guests, optionalGuests) = (addresses, optional)
        if !addresses.isEmpty || !optional.isEmpty { notify = .all }
    }

    public var repeats: Bool { recurrence != nil || ends != nil || every != nil || days != nil || until != nil || count != nil }

    func changesDay(of event: Event, in zone: TimeZone) -> Bool {
        guard let start else { return false }
        let display = displayZone ?? zone
        let old = event.start.instant(in: display)
        guard allDay == nil, let startZone, let eventZone = event.start.zone else {
            return !Calendar.gregorian(display).isDate(old, inSameDayAs: start)
        }
        return !Calendar.gregorian(eventZone).isDate(old, inSameDayAs: start.keepingWallTime(from: startZone, to: eventZone))
    }

    var movesTime: Bool { start != nil || end != nil || length != nil || allDay != nil || startZone != nil || endZone != nil }

    var creating: EventEdit {
        var edit = self
        if edit.kind == .birthday {
            edit.allDay = true
            edit.visibility = .private
        }
        if edit.allDay == true, edit.availability == nil { edit.availability = .free }
        return edit
    }

    var savedProperties: [String: String]? {
        zoom == false ? (properties ?? [:]).merging([Zoom.property: ""]) { $1 } : properties
    }

    func details(current: Event?, autoMeet: Bool = false) throws -> [String: JSON] {
        var fields: [String: JSON] = [:]
        if let title { fields["summary"] = .string(title) }
        if let location { fields["location"] = location.isEmpty ? .null : .string(location) }
        if let description { fields["description"] = description.isEmpty ? .null : .string(description) }
        if let allowed = guestsCanModify { fields["guestsCanModify"] = .bool(allowed) }
        if let allowed = guestsCanInviteOthers { fields["guestsCanInviteOthers"] = .bool(allowed) }
        if let allowed = guestsCanSeeOtherGuests { fields["guestsCanSeeOtherGuests"] = .bool(allowed) }
        if let colorId {
            fields["colorId"] = colorId.isEmpty ? .null : .string(colorId)
            if current?.eventLabelId != nil { fields["eventLabelId"] = .null }
        }
        if let visibility { fields["visibility"] = .string(visibility.rawValue) }
        if let availability { fields["transparency"] = .string(availability.rawValue) }

        if !guests.isEmpty || !optionalGuests.isEmpty || !removeGuests.isEmpty {
            var attendees = current?.attendees ?? []
            attendees.removeAll { guest in removeGuests.contains { guest.has($0) } }
            for (addresses, optional) in [(guests, false), (optionalGuests, true)] {
                for address in addresses {
                    if let index = attendees.firstIndex(where: { $0.has(address) }) {
                        attendees[index].optional = optional
                    } else {
                        attendees.append(Event.Attendee(email: address, optional: optional))
                    }
                }
            }
            fields["attendees"] = try JSON(attendees)
        }

        if !attachments.isEmpty || !removeAttachments.isEmpty {
            var attachments = current?.attachments ?? []
            let removed = removeAttachments.map(Self.driveID)
            attachments.removeAll { removed.contains(Self.driveID($0.fileUrl)) }
            for url in self.attachments where !attachments.contains(where: { Self.driveID($0.fileUrl) == Self.driveID(url) }) {
                attachments.append(Event.Attachment(fileUrl: url))
            }
            fields["attachments"] = try JSON(attachments)
        }

        let hadGuests = current?.attendees?.isEmpty == false
        if meet == true && current?.hangoutLink == nil || autoMeet && !hadGuests && meet == nil && zoom != true && current?.videoLink == nil && MeetingLink.find(in: location ?? current?.location ?? "") == nil {
            fields["conferenceData"] = Events.newMeet
        } else if meet == false {
            fields["conferenceData"] = .null
        }

        if let reminders {
            fields["reminders"] = reminders.useDefault ? ["useDefault": .bool(true), "overrides": .null] : try JSON(reminders)
        }

        if let kind { fields["eventType"] = .string(kind.rawValue) }
        var properties: [String: JSON] = [:]
        if let mode = autoDecline { properties["autoDeclineMode"] = .string(mode.rawValue) }
        if let message = declineMessage { properties["declineMessage"] = .string(message) }
        if let status = chatStatus { properties["chatStatus"] = .string(status.rawValue) }
        if kind == .birthday { properties["type"] = .string("birthday") }
        if let place = workingLocation {
            properties["type"] = .string(place.rawValue)
            for other in Event.WorkingPlace.allCases { properties[other.rawValue] = .null }
            properties[place.rawValue] = workingLabel.map { ["label": .string($0)] } ?? [:]
        }
        guard !properties.isEmpty else { return fields }
        let eventType = kind ?? current?.eventType ?? .default
        guard [.birthday, .focusTime, .outOfOffice, .workingLocation].contains(eventType) else {
            throw HTTPError(400, "these options need an event of type focusTime, outOfOffice or workingLocation", reason: "invalid")
        }
        fields[eventType.rawValue + "Properties"] = .object(properties)
        return fields
    }

    func times(current: Event?, userZone: TimeZone, defaultLength: Int) throws -> (start: Event.Time, end: Event.Time, recurrence: [String]?) {
        var edit = self
        let startZone = edit.startZone ?? current?.start.zone ?? userZone
        let endZone = edit.endZone ?? current?.end.zone ?? startZone
        let wasAllDay = current?.start.isDay ?? false
        let allDay = edit.allDay ?? wasAllDay
        let oldStart = current?.start.instant(in: startZone)
        let oldEnd = current?.end.instant(in: endZone)
        guard var start = edit.start ?? oldStart else { throw HTTPError(400, "an event needs a start") }
        let calendar = Calendar.gregorian(edit.startZone ?? userZone)
        if edit.kind == .birthday {
            let leapDay = calendar.component(.month, from: start) == 2 && calendar.component(.day, from: start) == 29
            edit.recurrence = [leapDay ? "RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1" : "RRULE:FREQ=YEARLY"]
        }

        var end: Date
        if let given = edit.end {
            end = given
        } else if edit.keepEnd, let oldEnd {
            end = oldEnd
        } else if let length = edit.length {
            end = start + TimeInterval(length * 60)
        } else if let oldStart, let oldEnd, wasAllDay && allDay {
            end = calendar.adding(days: calendar.days(from: oldStart, to: oldEnd), to: start)
        } else if let oldStart, let oldEnd, !wasAllDay {
            end = start + oldEnd.timeIntervalSince(oldStart)
        } else {
            end = allDay ? start : start + TimeInterval(defaultLength * 60)
        }

        var recurrence: [String]?
        let rules = current?.recurrence ?? []
        if edit.repeats || !rules.isEmpty {
            let oldZone = current?.start.zone ?? userZone
            let old = Placement(start: current?.start.instant(in: oldZone) ?? start, zone: oldZone, allDay: wasAllDay)
            let planned = try RepeatRules(lines: rules, placement: old).edited(to: Placement(start: start, zone: startZone, allDay: allDay), edit)
            end = allDay ? calendar.adding(days: calendar.days(from: start, to: planned.start), to: end)
                : planned.start + end.timeIntervalSince(start)
            start = planned.start
            if planned.lines != rules { recurrence = planned.lines }
        }

        if allDay {
            start = calendar.startOfDay(for: start)
            let lastDay = calendar.startOfDay(for: end - 1)
            end = max(calendar.adding(days: 1, to: lastDay), calendar.adding(days: 1, to: start))
            let day: Set<Calendar.Component> = [.year, .month, .day]
            return (.day(calendar.dateComponents(day, from: start)), .day(calendar.dateComponents(day, from: end)), recurrence)
        }
        let startsRepeating = rules.isEmpty && recurrence?.isEmpty == false
        func moment(_ date: Date, zone: TimeZone, original: Event.Time?, explicitZone: TimeZone?) -> Event.Time {
            if let original, !original.isDay, original.instant(in: zone) == date, explicitZone == nil,
                original.zone != nil || !startsRepeating {
                return original
            }
            return .moment(date, zone: zone.identifier)
        }
        return (
            moment(start, zone: startZone, original: current?.start, explicitZone: edit.startZone),
            moment(end, zone: endZone, original: current?.end, explicitZone: edit.endZone), recurrence
        )
    }

    private static func driveID(_ url: String) -> String {
        guard let parts = URLComponents(string: url) else { return url }
        if let id = parts.queryItems?.first(where: { $0.name == "id" })?.value { return id }
        let path = parts.path.split(separator: "/")
        if let folder = path.firstIndex(of: "d"), folder + 1 < path.endIndex { return String(path[folder + 1]) }
        return url
    }
}
