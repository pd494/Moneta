import Foundation

package enum Notify: String {
    case all, external, none

    var updates: String { self == .external ? "externalOnly" : rawValue }
}

package struct EventEdit {
    package var title: String?
    package var description: String?
    package var location: String?
    package var start: Date?
    package var end: Date?
    package var length: Int?
    package var allDay: Bool?
    package var keepEnd = false
    package var startZone: TimeZone?
    package var endZone: TimeZone?
    package var calendar: String?
    package var recurrence: [String]?
    package var every: Int?
    package var days: [String]?
    package var until: Date?
    package var count: Int?
    package var anchor: Date?
    package var excluding: [Date] = []
    package var guests: [String] = []
    package var optionalGuests: [String] = []
    package var removeGuests: [String] = []
    package var guestsCanModify: Bool?
    package var guestsCanInviteOthers: Bool?
    package var guestsCanSeeOtherGuests: Bool?
    package var meet: Bool?
    package var attachments: [String] = []
    package var removeAttachments: [String] = []
    package var reminders: Event.Reminders?
    package var colorId: String?
    package var visibility: Event.Visibility?
    package var availability: Event.Availability?
    package var kind: Event.Kind?
    package var autoDecline: Event.AutoDecline?
    package var declineMessage: String?
    package var chatStatus: Event.ChatStatus?
    package var workingLocation: Event.WorkingPlace?
    package var workingLabel: String?
    package var properties: [String: String]?
    package var notify = Notify.none

    package init() {}

    package var repeats: Bool { recurrence != nil || every != nil || days != nil || until != nil || count != nil }

    var movesTime: Bool { start != nil || end != nil || length != nil || allDay != nil || startZone != nil || endZone != nil }
}

extension Moneta {
    package func events(in calendars: [String], from: Date? = nil, to: Date? = nil, matching text: String? = nil, shared: String? = nil, deleted: Bool = false, showDeclined: Bool = true
    ) async throws -> [Event] {
        var ids: [String] = []
        for id in calendars where !ids.contains(id) { ids.append(id) }
        if ids.isEmpty {
            for entry in try await self.calendars() where entry.selected == true { ids.append(entry.id) }
        }
        var query = ["maxResults": "2500"]
        if let from { query["timeMin"] = from.formatted(.iso8601) }
        if let to { query["timeMax"] = to.formatted(.iso8601) }
        if from != nil || to != nil { query["singleEvents"] = "true" }
        if let text { query["q"] = text }
        if let shared { query["sharedExtendedProperty"] = shared }
        if deleted { query["showDeleted"] = "true" }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var found: [Event] = []
        for id in ids {
            for item in try await googleList("calendars/\(segment(id))/events", query: query, as: JSON.self) {
                if item["status"]?.string == "cancelled", !deleted { continue }
                var event = try decoder.decode(Event.self, from: JSONEncoder().encode(item))
                if !showDeclined, event.declined { continue }
                event.calendar = id
                found.append(event)
            }
        }
        let zone = try await timeZone()
        found.sort { $0.start.instant(in: zone) < $1.start.instant(in: zone) }
        return found
    }

    package func event(_ id: String, in calendar: String) async throws -> Event {
        try await call("GET", calendar, "/\(segment(id))")
    }

    package func meetLink(of id: String, in calendar: String) async throws -> String {
        guard let link = try await live(id, in: calendar).videoLink else { throw HTTPError(404, "the event has no video link") }
        return link
    }

    package func createEvent(in calendar: String, _ edit: EventEdit) async throws -> Event {
        try await call("POST", calendar, body: .object(try await eventFields(of: creating(edit), current: nil)), write: true, notify: edit.notify)
    }

    package func restoreEvent(_ id: String, in calendar: String) async throws -> Event {
        var target = id
        if let series = try await event(id, in: calendar).recurringEventId, try await event(series, in: calendar).status == "cancelled" { target = series }
        return try await update(target, in: calendar, fields: ["status": .string("confirmed")], notify: .none)
    }

    package func duplicateEvent(_ id: String, in calendar: String, to destination: String? = nil, notify: Notify = .none) async throws -> Event {
        let source = try await google("GET", "calendars/\(segment(calendar))/events/\(segment(id))", as: [String: JSON].self)
        if source["status"]?.string == "cancelled" { throw HTTPError(410, "the event was deleted", reason: "deleted") }
        return try await call("POST", destination ?? calendar, body: .object(duplicated(source)), write: true, notify: notify)
    }

    package func quickAdd(_ text: String, in calendar: String, _ edit: EventEdit) async throws -> Event {
        let added = try await call("POST", calendar, "/quickAdd", query: ["text": text], write: true)
        var edit = edit
        if let zone = edit.startZone, edit.start == nil, let from = added.start.zone {
            let wall = Calendar.gregorian(from).dateComponents([.year, .month, .day, .hour, .minute], from: added.start.instant(in: from))
            edit.start = Calendar.gregorian(zone).date(from: wall)
        }
        return try await patch(added, in: calendar, edit)
    }

    package func editEvent(_ id: String, in calendar: String, scope: Scope = .this, _ edit: EventEdit) async throws -> Event {
        let instance = try await live(id, in: calendar)
        guard let seriesID = instance.recurringEventId else {
            if scope == .this { return try await patch(instance, in: calendar, edit) }
            return try await applyToSeries(edit, dragged: instance, onto: instance, in: calendar)
        }
        switch scope {
        case .this:
            if edit.calendar != nil {
                throw HTTPError(400, "a repeating event moves to another calendar only with --scope all or --scope following", reason: "invalid")
            }
            if edit.repeats { throw HTTPError(400, "a repeat change on one occurrence needs scope following or all", reason: "invalid") }
            return try await patch(instance, in: calendar, edit)
        case .following:
            return try await editFollowing(instance, of: seriesID, in: calendar, edit)
        case .all:
            return try await applyToSeries(edit, dragged: instance, onto: live(seriesID, in: calendar), in: calendar)
        }
    }

    package func respond(
        to id: String, in calendar: String, scope: Scope = .this, _ response: Event.Response, comment: String? = nil, notify: Notify = .none
    ) async throws -> Event {
        let instance = try await live(id, in: calendar)
        guard let seriesID = instance.recurringEventId, scope != .this else {
            return try await answer(instance, in: calendar, response, comment: comment, notify: notify)
        }
        let series = try await live(seriesID, in: calendar)
        var earlier: [Event] = []
        if scope == .following {
            let zone = try await zone(of: series.start)
            let slot = instance.originalStartTime!.instant(in: zone)
            let from = Calendar.gregorian(zone).adding(days: -1, to: series.start.instant(in: zone))
            async let listed = instances(of: seriesID, in: calendar, from: from, to: slot)
            async let stored = exceptions(of: series, in: calendar)
            earlier = try await earlierInstances(before: slot, from: listed, exceptions: stored.map(\.event), in: zone)
        }
        let answered = try await answer(series, in: calendar, response, comment: comment, notify: notify)
        let seriesComment = answered.attendees?.first { $0.me == true }?.comment
        for (index, item) in earlier.enumerated() {
            guard let mine = item.attendees?.first(where: { $0.me == true }) else { continue }
            if mine.responseStatus != response || mine.comment != seriesComment {
                do {
                    _ = try await saveAnswer(mine, to: item.id, in: calendar, notify: .none)
                } catch {
                    throw savedError(error, "The series answer was saved. Check the \(earlier.count - index) remaining earlier instances starting at \(item.id).")
                }
            }
        }
        return scope == .all ? answered : try await event(id, in: calendar)
    }

    func zone(of time: Event.Time) async throws -> TimeZone {
        if let zone = time.zone { return zone }
        return try await timeZone()
    }

    private func answer(_ target: Event, in calendar: String, _ response: Event.Response, comment: String?, notify: Notify) async throws -> Event {
        guard var mine = target.attendees?.first(where: { $0.me == true }) else { throw HTTPError(404, "you are not a guest of this event") }
        mine.responseStatus = response
        if let comment { mine.comment = comment }
        return try await saveAnswer(mine, to: target.id, in: calendar, notify: notify)
    }

    private func saveAnswer(_ mine: Event.Attendee, to id: String, in calendar: String, notify: Notify) async throws -> Event {
        try await update(id, in: calendar, fields: ["attendeesOmitted": .bool(true), "attendees": .array([try JSON(mine)])], notify: notify)
    }

    package func deleteEvent(_ id: String, in calendar: String, scope: Scope = .this, notify: Notify = .none) async throws {
        let instance = try await live(id, in: calendar)
        guard let seriesID = instance.recurringEventId, scope != .this else {
            return try await removeEventResource(instance, in: calendar, notify: notify)
        }
        guard scope == .following else {
            return try await removeEventResource(live(seriesID, in: calendar), in: calendar, notify: notify)
        }
        let tail = try await split(instance, of: seriesID, in: calendar)
        guard let earlierRules = tail.earlierRules else {
            return try await removeEventResource(tail.series, in: calendar, notify: notify)
        }
        try await setRecurrence(earlierRules, of: tail.series, in: calendar, notify: notify)
    }

    func removeEventResource(_ event: Event, in calendar: String, notify: Notify) async throws {
        _ = try await google("DELETE", "calendars/\(segment(calendar))/events/\(segment(event.id))", query: ["sendUpdates": notify.updates], as: JSON.self)
    }

    package func importEvents(_ text: String, into calendar: String) async throws -> [Event] {
        var imported: [Event] = []
        for body in try parseICalendar(text, defaultZone: try await timeZone()) {
            imported.append(try await call("POST", calendar, "/import", body: body))
        }
        return imported
    }

    private func live(_ id: String, in calendar: String) async throws -> Event {
        let event = try await event(id, in: calendar)
        if event.status == "cancelled" { throw HTTPError(410, "the event was deleted", reason: "deleted") }
        if event.recurringEventId != nil && event.originalStartTime == nil { throw HTTPError(410, "missing original occurrence") }
        return event
    }

    func moveEvent(_ event: Event, from calendar: String, to destination: String, notify: Notify) async throws -> Event {
        var moved = try await call("POST", calendar, "/\(segment(event.id))/move", query: ["destination": destination], write: true, notify: notify)
        moved.calendar = destination
        return moved
    }

    func patch(_ event: Event, in calendar: String, _ edit: EventEdit, seeded: [String: JSON] = [:]) async throws -> Event {
        var event = event
        var body = try await eventFields(of: edit, current: event)
        for (key, value) in seeded where body[key] == nil { body[key] = value }
        let place = edit.calendar ?? calendar
        if place != calendar {
            event = try await moveEvent(event, from: calendar, to: place, notify: edit.notify)
        }
        guard !body.isEmpty else { return event }
        do {
            return try await update(event.id, in: place, fields: body, notify: edit.notify)
        } catch let updateError {
            guard place != calendar else { throw updateError }
            do {
                _ = try await moveEvent(event, from: place, to: calendar, notify: edit.notify)
            } catch {
                throw savedError(updateError, "The event is on the destination calendar \(place). Moving it back failed: \(error.localizedDescription)")
            }
            throw updateError
        }
    }

    func update(_ id: String, in calendar: String, fields: [String: JSON], notify: Notify) async throws -> Event {
        try await call("PATCH", calendar, "/\(segment(id))", body: .object(fields), write: true, notify: notify)
    }

    func call(
        _ method: String, _ calendar: String, _ path: String = "", query: [String: String] = [:], body: JSON? = nil, write: Bool = false,
        notify: Notify = .none
    ) async throws -> Event {
        var query = query
        if write {
            query["sendUpdates"] = notify.updates
            query["conferenceDataVersion"] = "1"
            query["supportsAttachments"] = "true"
        }
        var event = try await google(method, "calendars/\(segment(calendar))/events" + path, query: query, body: body, as: Event.self)
        event.calendar = calendar
        return event
    }

    func eventFields(of edit: EventEdit, current: Event?) async throws -> [String: JSON] {
        var autoMeet = false
        if !edit.guests.isEmpty || !edit.optionalGuests.isEmpty {
            autoMeet = try await google("GET", "users/me/settings/autoAddHangouts", as: Setting.self).value == "true"
        }
        var fields = try details(of: edit, current: current, autoMeet: autoMeet)
        if let title = edit.title { fields["summary"] = .string(title) }
        if let location = edit.location { fields["location"] = location.isEmpty ? .null : .string(location) }
        if let description = edit.description { fields["description"] = description.isEmpty ? .null : .string(description) }
        if let properties = edit.properties {
            let kept = current == nil ? properties.filter { !$0.value.isEmpty } : properties
            fields["extendedProperties"] = ["shared": .object(kept.mapValues { $0.isEmpty ? .null : .string($0) })]
        }
        if current == nil || edit.movesTime || edit.repeats {
            async let zone = timeZone()
            async let length = google("GET", "users/me/settings/defaultEventLength", as: Setting.self)
            let times = try times(of: edit, current: current, userZone: await zone, defaultLength: Int(await length.value)!)
            fields["start"] = times.start
            fields["end"] = times.end
            if let recurrence = times.recurrence { fields["recurrence"] = try JSON(recurrence) }
            if current?.start.isDay == true, edit.allDay == false, edit.reminders == nil {
                fields["reminders"] = ["useDefault": .bool(true), "overrides": .null]
            }
        }
        return fields
    }
}

func creating(_ edit: EventEdit) -> EventEdit {
    var edit = edit
    if edit.kind == .birthday {
        edit.allDay = true
        edit.visibility = .private
    }
    if edit.allDay == true, edit.availability == nil { edit.availability = .free }
    return edit
}

let copied: Set = [
    "summary", "description", "location", "start", "end", "recurrence", "reminders", "colorId", "transparency", "visibility",
    "guestsCanModify", "guestsCanInviteOthers", "guestsCanSeeOtherGuests", "attachments", "source",
    "focusTimeProperties", "outOfOfficeProperties", "workingLocationProperties",
]

func guestMembership(_ value: JSON?) -> JSON? {
    guard case .array(let guests)? = value else { return nil }
    var copies: [JSON] = []
    for guest in guests {
        var copy: [String: JSON] = [:]
        for key in ["email", "optional", "displayName"] { copy[key] = guest[key] }
        copies.append(.object(copy))
    }
    return .array(copies)
}

func duplicated(_ source: [String: JSON]) -> [String: JSON] {
    var body = source.filter { copied.contains($0.key) }
    if let kind = source["eventType"]?.string, ["focusTime", "outOfOffice", "workingLocation"].contains(kind) { body["eventType"] = .string(kind) }
    if let guests = guestMembership(source["attendees"]) { body["attendees"] = guests }
    if source["hangoutLink"] != nil { body["conferenceData"] = newMeet }
    return body
}

func details(of edit: EventEdit, current: Event?, autoMeet: Bool = false) throws -> [String: JSON] {
    var fields: [String: JSON] = [:]
    if let allowed = edit.guestsCanModify { fields["guestsCanModify"] = .bool(allowed) }
    if let allowed = edit.guestsCanInviteOthers { fields["guestsCanInviteOthers"] = .bool(allowed) }
    if let allowed = edit.guestsCanSeeOtherGuests { fields["guestsCanSeeOtherGuests"] = .bool(allowed) }
    if let colorId = edit.colorId { fields["colorId"] = colorId.isEmpty ? .null : .string(colorId) }
    if let visibility = edit.visibility { fields["visibility"] = .string(visibility.rawValue) }
    if let availability = edit.availability { fields["transparency"] = .string(availability.rawValue) }

    if !edit.guests.isEmpty || !edit.optionalGuests.isEmpty || !edit.removeGuests.isEmpty {
        var attendees = current?.attendees ?? []
        attendees.removeAll { guest in edit.removeGuests.contains { guest.has($0) } }
        for (addresses, optional) in [(edit.guests, false), (edit.optionalGuests, true)] {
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

    if !edit.attachments.isEmpty || !edit.removeAttachments.isEmpty {
        var attachments = current?.attachments ?? []
        let removed = edit.removeAttachments.map(driveID)
        attachments.removeAll { removed.contains(driveID($0.fileUrl)) }
        for url in edit.attachments where !attachments.contains(where: { driveID($0.fileUrl) == driveID(url) }) {
            attachments.append(Event.Attachment(fileUrl: url))
        }
        fields["attachments"] = try JSON(attachments)
    }

    let hadGuests = current?.attendees?.isEmpty == false
    if edit.meet == true && current?.hangoutLink == nil || autoMeet && !hadGuests && edit.meet == nil && current?.videoLink == nil {
        fields["conferenceData"] = newMeet
    } else if edit.meet == false {
        fields["conferenceData"] = .null
    }

    if let reminders = edit.reminders {
        fields["reminders"] = reminders.useDefault ? ["useDefault": .bool(true), "overrides": .null] : try JSON(reminders)
    }

    if let kind = edit.kind { fields["eventType"] = .string(kind.rawValue) }
    var properties: [String: JSON] = [:]
    if let mode = edit.autoDecline { properties["autoDeclineMode"] = .string(mode.rawValue) }
    if let message = edit.declineMessage { properties["declineMessage"] = .string(message) }
    if let status = edit.chatStatus { properties["chatStatus"] = .string(status.rawValue) }
    if edit.kind == .birthday { properties["type"] = .string("birthday") }
    if let place = edit.workingLocation {
        properties["type"] = .string(place.rawValue)
        for other in Event.WorkingPlace.allCases { properties[other.rawValue] = .null }
        properties[place.rawValue] = edit.workingLabel.map { ["label": .string($0)] } ?? [:]
    }
    guard !properties.isEmpty else { return fields }
    let kind = edit.kind ?? current?.eventType ?? .default
    guard [.birthday, .focusTime, .outOfOffice, .workingLocation].contains(kind) else {
        throw HTTPError(400, "these options need an event of type focusTime, outOfOffice or workingLocation", reason: "invalid")
    }
    fields[kind.rawValue + "Properties"] = .object(properties)
    return fields
}

var newMeet: JSON {
    ["createRequest": ["requestId": .string(UUID().uuidString), "conferenceSolutionKey": ["type": .string("hangoutsMeet")]]]
}

func driveID(_ url: String) -> String {
    guard let parts = URLComponents(string: url) else { return url }
    if let id = parts.queryItems?.first(where: { $0.name == "id" })?.value { return id }
    let path = parts.path.split(separator: "/")
    if let folder = path.firstIndex(of: "d"), folder + 1 < path.endIndex { return String(path[folder + 1]) }
    return url
}

func times(of edit: EventEdit, current: Event?, userZone: TimeZone, defaultLength: Int) throws -> (start: JSON, end: JSON, recurrence: [String]?) {
    let startZone = edit.startZone ?? current?.start.zone ?? userZone
    let endZone = edit.endZone ?? current?.end.zone ?? startZone
    let wasAllDay = current?.start.isDay ?? false
    let allDay = edit.allDay ?? wasAllDay
    let oldStart = current?.start.instant(in: startZone)
    let oldEnd = current?.end.instant(in: endZone)
    guard var start = edit.start ?? oldStart else { throw HTTPError(400, "an event needs a start") }
    let calendar = Calendar.gregorian(edit.startZone ?? userZone)
    var edit = edit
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
        let planned = try editRules(rules, from: old, to: Placement(start: start, zone: startZone, allDay: allDay), edit)
        end = allDay ? calendar.adding(days: calendar.days(from: start, to: planned.start), to: end)
            : planned.start + end.timeIntervalSince(start)
        start = planned.start
        if planned.lines != rules { recurrence = planned.lines }
    }

    if allDay {
        start = calendar.startOfDay(for: start)
        let lastDay = calendar.startOfDay(for: end - 1)
        end = max(calendar.adding(days: 1, to: lastDay), calendar.adding(days: 1, to: start))
        let day = Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
        return (
            ["date": .string(start.formatted(day)), "dateTime": .null, "timeZone": .null],
            ["date": .string(end.formatted(day)), "dateTime": .null, "timeZone": .null],
            recurrence
        )
    }
    return (moment(start, in: startZone), moment(end, in: endZone), recurrence)
}

func moment(_ date: Date, in zone: TimeZone) -> JSON {
    let wall = Calendar.gregorian(zone)
    let firstMatch = wall.date(from: wall.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date))!
    let repeated = date.timeIntervalSince(firstMatch) >= 1
    return ["dateTime": .string(date.formatted(.iso8601)), "timeZone": .string(repeated ? "UTC" : zone.identifier), "date": .null]
}

func earlierInstances(before slot: Date, from listed: [Event], exceptions: [Event], in zone: TimeZone) -> [Event] {
    var seen: Set<String> = []
    var result: [Event] = []
    for item in listed + exceptions
    where item.status != "cancelled" && (item.originalStartTime ?? item.start).instant(in: zone) < slot && seen.insert(item.id).inserted {
        result.append(item)
    }
    return result
}
