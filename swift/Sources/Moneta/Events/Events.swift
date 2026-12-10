import Foundation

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

    package var repeats: Bool { recurrence != nil || every != nil || days != nil || until != nil || count != nil }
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
    package var workingLocation: Event.WorkingLocation.Place?
    package var workingLabel: String?

    var movesTime: Bool {
        start != nil || end != nil || length != nil || allDay != nil || startZone != nil || endZone != nil
    }
    package var properties: [String: String]?

    package init() {}
}

extension Moneta {
    package func events(in calendars: [String], from: Date? = nil, to: Date? = nil, matching text: String? = nil, shared: String? = nil, deleted: Bool = false) async throws -> [Event] {
        var ids = calendars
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
                if item["status"]?.string == "cancelled", !deleted || item["recurringEventId"] == nil { continue }
                var event = try decoder.decode(Event.self, from: JSONEncoder().encode(item))
                event.calendar = id
                found.append(event)
            }
        }
        guard found.count > 1 else { return found }
        let zone = try await timeZone()
        found.sort { $0.start.instant(in: zone) < $1.start.instant(in: zone) }
        return found
    }

    package func event(_ id: String, in calendar: String) async throws -> Event {
        try await call("GET", calendar, "/\(segment(id))")
    }

    package func meetLink(of id: String, in calendar: String) async throws -> String {
        guard let link = try await live(id, in: calendar).hangoutLink else { throw HTTPError(404, "the event has no Meet link") }
        return link
    }

    package func createEvent(in calendar: String, _ edit: EventEdit) async throws -> Event {
        var edit = edit
        if edit.allDay == true, edit.availability == nil { edit.availability = .free }
        return try await call("POST", calendar, body: .object(try await fields(of: edit, current: nil)), write: true)
    }

    package func quickAdd(_ text: String, in calendar: String, _ edit: EventEdit) async throws -> Event {
        let added = try await call("POST", calendar, "/quickAdd", query: ["text": text], write: true)
        var edit = edit
        if let zone = edit.startZone, edit.start == nil, let from = added.start.zone {
            let wall = Calendar.gregorian(from).dateComponents([.year, .month, .day, .hour, .minute], from: added.start.instant(in: from))
            edit.start = Calendar.gregorian(zone).date(from: wall)
        }
        do {
            return try await patch(added, in: calendar, edit)
        } catch {
            try? await deleteEvent(added.id, in: calendar)
            throw error
        }
    }

    package func editEvent(_ id: String, in calendar: String, scope: Scope = .this, _ edit: EventEdit) async throws -> Event {
        let instance = try await live(id, in: calendar)
        if scope == .this {
            if edit.repeats, instance.recurringEventId != nil {
                throw HTTPError(400, "a repeat change on one occurrence needs scope following or all", reason: "invalid")
            }
            return try await patch(instance, in: calendar, edit)
        }
        if scope == .following, let edited = try await editFollowing(instance, in: calendar, edit) { return edited }
        let series = try await event(instance.recurringEventId ?? id, in: calendar)
        return try await applyToSeries(edit, dragged: instance, onto: series, in: calendar)
    }

    package func respond(to id: String, in calendar: String, _ response: Event.Response, comment: String? = nil) async throws -> Event {
        var attendees = try await live(id, in: calendar).attendees ?? []
        guard let index = attendees.firstIndex(where: { $0.me == true }) else { throw HTTPError(404, "you are not a guest of this event") }
        attendees[index].responseStatus = response
        if let comment { attendees[index].comment = comment }
        return try await call("PATCH", calendar, "/\(segment(id))", body: ["attendees": try JSON(attendees)], write: true)
    }

    package func deleteEvent(_ id: String, in calendar: String, scope: Scope = .this) async throws {
        let instance = try await live(id, in: calendar)
        if scope == .following, let tail = try await split(instance, in: calendar) {
            return try await setRecurrence(tail.old, of: tail.series, in: calendar)
        }
        let target = scope == .this ? id : instance.recurringEventId ?? id
        try await google("DELETE", "calendars/\(segment(calendar))/events/\(segment(target))", query: ["sendUpdates": "none"])
    }

    package func importEvents(_ text: String, into calendar: String) async throws -> [Event] {
        let bodies = try parseICalendar(text, defaultZone: try await timeZone())
        var imported: [Event] = []
        do {
            for body in bodies {
                imported.append(try await call("POST", calendar, "/import", body: body))
            }
        } catch let error as HTTPError {
            let progress = "\nImported \(imported.count) of \(bodies.count) events. Run the same import again. The same UID updates the same event."
            throw HTTPError(error.status, error.message + progress, reason: error.reason)
        }
        return imported
    }

    private func live(_ id: String, in calendar: String) async throws -> Event {
        let event = try await event(id, in: calendar)
        if event.status == "cancelled" { throw HTTPError(410, "the event was deleted", reason: "deleted") }
        return event
    }

    func patch(_ event: Event, in calendar: String, _ edit: EventEdit) async throws -> Event {
        var event = event
        let body = try await fields(of: edit, current: event)
        if !body.isEmpty {
            event = try await call("PATCH", calendar, "/\(segment(event.id))", body: .object(body), write: true)
        }
        if let destination = edit.calendar {
            event = try await call("POST", calendar, "/\(segment(event.id))/move", query: ["destination": destination], write: true)
            event.calendar = destination
        }
        return event
    }

    func call(
        _ method: String, _ calendar: String, _ path: String = "", query: [String: String] = [:], body: JSON? = nil, write: Bool = false
    ) async throws -> Event {
        var query = query
        if write {
            query["sendUpdates"] = "none"
            query["conferenceDataVersion"] = "1"
            query["supportsAttachments"] = "true"
        }
        var event = try await google(method, "calendars/\(segment(calendar))/events" + path, query: query, body: body, as: Event.self)
        event.calendar = calendar
        return event
    }

    private func fields(of edit: EventEdit, current: Event?) async throws -> [String: JSON] {
        var fields: [String: JSON] = [:]
        if let title = edit.title { fields["summary"] = .string(title) }
        for (key, value) in [("location", edit.location), ("description", edit.description)] {
            if let value { fields[key] = value.isEmpty ? .null : .string(value) }
        }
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
            if current?.start.isDay == true, edit.allDay == false {
                fields["reminders"] = ["useDefault": .bool(true), "overrides": .null]
            }
        }
        fields.merge(try details(of: edit, current: current)) { $1 }
        return fields
    }
}

func details(of edit: EventEdit, current: Event?) throws -> [String: JSON] {
    var fields: [String: JSON] = [:]
    let permissions = [
        ("guestsCanModify", edit.guestsCanModify), ("guestsCanInviteOthers", edit.guestsCanInviteOthers),
        ("guestsCanSeeOtherGuests", edit.guestsCanSeeOtherGuests),
    ]
    for (name, value) in permissions {
        if let value { fields[name] = .bool(value) }
    }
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

    if edit.meet == true, current?.hangoutLink == nil {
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
    if let place = edit.workingLocation {
        properties["type"] = .string(place.rawValue)
        for other in Event.WorkingLocation.Place.allCases { properties[other.rawValue] = .null }
        properties[place.rawValue] = edit.workingLabel.map { ["label": .string($0)] } ?? [:]
    }
    if let kind = edit.kind ?? current?.eventType, !properties.isEmpty { fields[kind.rawValue + "Properties"] = .object(properties) }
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
    let storedEndZone = current?.end.zone.flatMap { ["UTC", "Etc/GMT", "GMT"].contains($0.identifier) ? nil : $0 }
    let endZone = edit.endZone ?? storedEndZone ?? startZone
    let wasAllDay = current?.start.isDay ?? false
    let allDay = edit.allDay ?? wasAllDay
    let oldStart = current?.start.instant(in: startZone)
    let oldEnd = current?.end.instant(in: endZone)
    guard var start = edit.start ?? oldStart else { throw HTTPError(400, "an event needs a start") }
    let calendar = Calendar.gregorian(edit.startZone ?? userZone)

    var end: Date
    if let given = edit.end {
        end = given
    } else if edit.keepEnd, let oldEnd {
        end = oldEnd
    } else if let length = edit.length {
        end = start + TimeInterval(length * 60)
    } else if let oldStart, let oldEnd {
        if wasAllDay && allDay {
            end = calendar.adding(days: calendar.days(from: oldStart, to: oldEnd), to: start)
        } else if wasAllDay {
            end = start + TimeInterval(defaultLength * 60)
        } else {
            end = start + oldEnd.timeIntervalSince(oldStart)
        }
    } else {
        end = allDay ? start : start + TimeInterval(defaultLength * 60)
    }

    var recurrence: [String]?
    let rules = current?.recurrence ?? []
    if edit.repeats || !rules.isEmpty {
        let oldZone = current?.start.zone ?? userZone
        let old = Placement(start: current?.start.instant(in: oldZone) ?? start, zone: oldZone, allDay: wasAllDay)
        let planned = try editRules(rules, from: old, to: Placement(start: start, zone: startZone, allDay: allDay), edit)
        end = Calendar.gregorian(endZone).adding(days: Calendar.gregorian(startZone).days(from: start, to: planned.start), to: end)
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

private func moment(_ date: Date, in zone: TimeZone) -> JSON {
    let wall = Calendar.gregorian(zone)
    let repeated = wall.date(from: wall.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)) != date
    return ["dateTime": .string(date.formatted(.iso8601)), "timeZone": .string(repeated ? "UTC" : zone.identifier), "date": .null]
}
