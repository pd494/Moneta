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

    package init() {}
}

extension Moneta {
    package func events(in calendars: [String], from: Date? = nil, to: Date? = nil, matching text: String? = nil, deleted: Bool = false) async throws -> [Event] {
        var ids = calendars
        if ids.isEmpty {
            for entry in try await self.calendars() where entry.selected == true { ids.append(entry.id) }
        }
        var query = ["maxResults": "2500"]
        if let from { query["timeMin"] = from.formatted(.iso8601) }
        if let to { query["timeMax"] = to.formatted(.iso8601) }
        if from != nil || to != nil { query["singleEvents"] = "true" }
        if let text { query["q"] = text }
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
        let zone = try await timeZone()
        found.sort { $0.start.instant(in: zone) < $1.start.instant(in: zone) }
        return found
    }

    package func event(_ id: String, in calendar: String) async throws -> Event {
        try await call("GET", calendar, "/\(segment(id))")
    }

    package func createEvent(in calendar: String, _ edit: EventEdit) async throws -> Event {
        try await call("POST", calendar, body: .object(try await fields(of: edit, current: nil)), write: true)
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
        if write { query["sendUpdates"] = "none" }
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
        if current == nil || edit.start != nil || edit.end != nil || edit.length != nil || edit.allDay != nil || edit.startZone != nil || edit.endZone != nil || edit.repeats {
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
        return fields
    }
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
