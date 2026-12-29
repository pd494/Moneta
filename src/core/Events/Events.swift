import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

public struct Events: Sendable {
    public enum Arrival: Sendable {
        case accounts([String])
        case unavailable(account: String)
        case calendars([CalendarListEntry], account: String? = nil)
        case events([Event], calendar: String, account: String? = nil)
        case changes([Event], deleted: Set<String>, calendar: String, account: String?)
    }

    let service: any CalendarService
    let calendars: Calendars

    public func on(_ account: String?) -> Events {
        Events(service: service.on(account), calendars: calendars.on(account))
    }

    var repeating: RepeatingEvents { RepeatingEvents(events: self) }

    package func list(in chosen: [String], from: Date? = nil, to: Date? = nil, matching text: String? = nil, shared: String? = nil, deleted: Bool = false, showDeclined: Bool = true
    ) async throws -> [Event] {
        var ids: [String] = []
        for id in chosen where !ids.contains(id) { ids.append(id) }
        if ids.isEmpty {
            for entry in try await calendars.list() where entry.selected == true { ids.append(entry.id) }
        }
        var query = ["maxResults": "2500"]
        if let from { query["timeMin"] = from.formatted(.iso8601) }
        if let to { query["timeMax"] = to.formatted(.iso8601) }
        if from != nil || to != nil { query["singleEvents"] = "true" }
        if let text { query["q"] = text }
        if let shared { query["sharedExtendedProperty"] = shared }
        if deleted { query["showDeleted"] = "true" }
        var found: [Event] = []
        for id in ids {
            for item in try await service.list("calendars/\(segment(id))/events", query: query, as: [String: JSON].self) {
                if item["status"]?.string == "cancelled", !deleted { continue }
                var event = try Event(item)
                if !showDeclined, event.declined { continue }
                event.calendar = id
                found.append(event)
            }
        }
        let zone = try await calendars.timeZone()
        found.sort { $0.start.instant(in: zone) < $1.start.instant(in: zone) }
        return found
    }

    public func everyCalendar(cachedIn cache: EventCache) -> AsyncThrowingStream<Arrival, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Arrival.self)
        let task = Task {
            do {
                let accounts = try await service.backend.calendarAccounts()
                try await cache.keep(accounts: accounts.map(\.id))
                continuation.yield(.accounts(accounts.map(\.id)))
                let painter = on((accounts.first { $0.status == .active } ?? accounts[0]).id)
                let recolored = Task { await painter.loadPalette(into: cache) }
                let failures = await withTaskGroup { group in
                    for account in accounts {
                        group.addTask { await on(account.id).syncAccount(account.id, into: cache, recolored: recolored) { continuation.yield($0) } }
                    }
                    return await group.reduce(into: []) { $0 += [$1].compactMap(\.self) }
                }
                if failures.count == accounts.count { throw failures[0] }
                continuation.finish()
            } catch let error as HTTPError where error.reason == Backend.missingAccount {
                try? await cache.keep(accounts: [])
                continuation.yield(.accounts([]))
                continuation.finish(throwing: error)
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func watchCalendars() async throws {
        try await LiveUpdates(backend: service.backend, calendars: calendars).register()
    }

    private func syncAccount(
        _ account: String, into cache: EventCache, recolored: Task<Bool, Never>, arrived: @escaping @Sendable (Arrival) -> Void
    ) async -> (any Error)? {
        do {
            let entries = try await cache.keep(calendars.list(), account: account)
            arrived(.calendars(entries, account: account))
            let everything = await recolored.value
            await withDiscardingTaskGroup { group in
                for entry in entries {
                    group.addTask {
                        if let arrival = await sync(entry, into: cache, everything: everything) { arrived(arrival) }
                    }
                }
            }
            return nil
        } catch {
            log.error("Loading calendars of account \(account) failed: \(error.localizedDescription)")
            arrived(.unavailable(account: account))
            return error
        }
    }

    private func loadPalette(into cache: EventCache) async -> Bool {
        do {
            guard try await !cache.palette().keys.contains(where: { Int($0) != nil }) else { return false }
            try await cache.keep(colors: calendars.colors().event.mapValues(\.background))
            return true
        } catch {
            log.error("Loading event colors failed: \(error.localizedDescription)")
            return false
        }
    }

    private func loadLabels(of items: [[String: JSON]], in entry: CalendarListEntry, into cache: EventCache) async {
        guard items.contains(where: { $0["eventLabelId"]?.string?.isEmpty == false }) else { return }
        do {
            let labels = try await calendars.labelColors(of: entry.id).map { (EventCache.label($0, in: entry.id), $1) }
            try await cache.keep(colors: Dictionary(uniqueKeysWithValues: labels))
        } catch {
            log.error("Loading event labels in \(entry.id) failed: \(error.localizedDescription)")
        }
    }

    private func sync(_ entry: CalendarListEntry, into cache: EventCache, everything: Bool) async -> Arrival? {
        var token = everything ? nil : try? await cache.syncToken(of: entry)
        for _ in 0..<2 {
            do {
                var query = ["maxResults": "2500"]
                query["syncToken"] = token
                let listed = try await service.listing("calendars/\(segment(entry.id))/events", query: query, as: [String: JSON].self)
                await loadLabels(of: listed.items, in: entry, into: cache)
                return try await cache.save(listed.items, in: entry, syncToken: listed.syncToken, replacing: token == nil)
            } catch let error as HTTPError where token != nil && [400, 410].contains(error.status) {
                token = nil
            } catch {
                log.error("Syncing calendar \(entry.id) failed: \(error.localizedDescription)")
            }
        }
        return nil
    }

    package func event(_ id: String, in calendar: String) async throws -> Event {
        try await call("GET", calendar, "/\(segment(id))")
    }

    package func meetLink(of id: String, in calendar: String) async throws -> String {
        guard let link = try await live(id, in: calendar).videoLink else { throw HTTPError(404, "the event has no video link") }
        return link
    }

    public func create(in calendar: String, _ edit: EventEdit) async throws -> Event {
        var fields = try await eventFields(of: edit.creating, current: nil)
        if let id = edit.id { fields["id"] = .string(id) }
        do {
            return try await call("POST", calendar, body: .object(fields), write: true, notify: edit.notify)
        } catch let error as HTTPError where error.status == 409 {
            guard let id = edit.id, let stored = try? await event(id, in: calendar), stored.status != "cancelled" else { throw error }
            return stored
        }
    }

    package func restore(_ id: String, in calendar: String) async throws -> Event {
        var target = id
        if let series = try await event(id, in: calendar).recurringEventId, try await event(series, in: calendar).status == "cancelled" { target = series }
        return try await update(target, in: calendar, fields: ["status": .string("confirmed")], notify: .none)
    }

    package func duplicate(_ id: String, in calendar: String, to destination: String? = nil, notify: Notify = .none) async throws -> Event {
        let source = try await service.request("GET", "calendars/\(segment(calendar))/events/\(segment(id))", as: [String: JSON].self)
        if source["status"]?.string == "cancelled" { throw HTTPError(410, "the event was deleted", reason: "deleted") }
        var body = Self.duplicated(source)
        if let destination, destination != calendar { body["eventLabelId"] = nil }
        return try await call("POST", destination ?? calendar, body: .object(body), write: true, notify: notify)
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

    public func edit(_ id: String, in calendar: String, scope: Scope = .this, _ edit: EventEdit) async throws -> Event {
        let instance: Event
        do {
            instance = try await live(id, in: calendar)
        } catch where Self.gone(error) {
            guard let moved = edit.calendar, moved != calendar else { throw error }
            var edit = edit
            edit.calendar = nil
            return try await self.edit(id, in: moved, scope: scope, edit)
        }
        guard let seriesID = instance.recurringEventId else {
            if scope == .this { return try await patch(instance, in: calendar, edit) }
            return try await repeating.applyToSeries(edit, dragged: instance, onto: instance, in: calendar)
        }
        switch scope {
        case .this:
            if edit.calendar != nil {
                throw HTTPError(400, "a repeating event moves to another calendar only with --scope all or --scope following", reason: "invalid")
            }
            if edit.repeats { throw HTTPError(400, "a repeat change on one occurrence needs scope following or all", reason: "invalid") }
            return try await patch(instance, in: calendar, edit)
        case .following:
            return try await repeating.editFollowing(instance, of: seriesID, in: calendar, edit)
        case .all:
            return try await repeating.applyToSeries(edit, dragged: instance, onto: live(seriesID, in: calendar), in: calendar)
        }
    }

    @discardableResult public func respond(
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
            async let listed = repeating.instances(of: seriesID, in: calendar, from: from, to: slot)
            async let stored = repeating.exceptions(of: series, in: calendar)
            earlier = try await Self.earlierInstances(before: slot, from: listed, exceptions: stored.map(\.event), in: zone)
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
        return try await calendars.timeZone()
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

    public func delete(_ id: String, in calendar: String, scope: Scope = .this, notify: Notify = .none) async throws {
        let instance = try await live(id, in: calendar)
        guard let seriesID = instance.recurringEventId, scope != .this else {
            return try await removeEventResource(instance.id, in: calendar, notify: notify)
        }
        guard scope == .following else {
            return try await removeEventResource(live(seriesID, in: calendar).id, in: calendar, notify: notify)
        }
        let tail = try await repeating.split(instance, of: seriesID, in: calendar)
        guard let earlierRules = tail.earlierRules else {
            return try await removeEventResource(tail.series.id, in: calendar, notify: notify)
        }
        try await repeating.setRecurrence(earlierRules, of: tail.series, in: calendar, notify: notify)
    }

    public static func wouldMailGuests(_ error: Error) -> Bool {
        (error as? HTTPError)?.reason == "guestsWouldBeNotified"
    }

    public static func gone(_ error: Error) -> Bool {
        (error as? HTTPError).map { [404, 410].contains($0.status) && $0.reason != Backend.missingAccount } == true
    }

    func removeEventResource(_ id: String, in calendar: String, notify: Notify) async throws {
        try await service.request("DELETE", "calendars/\(segment(calendar))/events/\(segment(id))", query: ["sendUpdates": notify.updates])
    }

    package func importICS(_ text: String, into calendar: String) async throws -> [Event] {
        var imported: [Event] = []
        for body in try ICS(defaultZone: try await calendars.timeZone()).parse(text) {
            imported.append(try await call("POST", calendar, "/import", body: body))
        }
        return imported
    }

    func live(_ id: String, in calendar: String) async throws -> Event {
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
            if body?["eventLabelId"]?.string?.isEmpty == false { query["eventLabelVersion"] = "1" }
        }
        var event = try await service.request(method, "calendars/\(segment(calendar))/events" + path, query: query, body: body, as: Event.self)
        event.calendar = calendar
        return event
    }

    func eventFields(of edit: EventEdit, current: Event?) async throws -> [String: JSON] {
        var autoMeet = false
        if !edit.guests.isEmpty || !edit.optionalGuests.isEmpty {
            autoMeet = try await calendars.autoAddsMeet()
        }
        var fields = try edit.details(current: current, autoMeet: autoMeet)
        if let properties = edit.savedProperties {
            let kept = current == nil ? properties.filter { !$0.value.isEmpty } : properties
            fields["extendedProperties"] = ["shared": .object(kept.mapValues { $0.isEmpty ? .null : .string($0) })]
        }
        if current == nil || edit.movesTime || edit.repeats {
            async let zone = calendars.timeZone()
            async let length = calendars.defaultEventLength()
            let times = try edit.times(current: current, userZone: await zone, defaultLength: await length)
            if times.start.wire != current?.start.wire { fields["start"] = times.start.wire }
            if times.end.wire != current?.end.wire { fields["end"] = times.end.wire }
            if let recurrence = times.recurrence { fields["recurrence"] = try JSON(recurrence) }
            if current?.start.isDay == true, edit.allDay == false, edit.reminders == nil {
                fields["reminders"] = ["useDefault": .bool(true), "overrides": .null]
            }
        }
        return fields
    }

    static let copied: Set = [
        "summary", "description", "location", "start", "end", "recurrence", "reminders", "colorId", "eventLabelId", "transparency", "visibility",
        "guestsCanModify", "guestsCanInviteOthers", "guestsCanSeeOtherGuests", "attachments", "source",
        "focusTimeProperties", "outOfOfficeProperties", "workingLocationProperties",
    ]

    static func guestMembership(_ value: JSON?) -> JSON? {
        guard case .array(let guests)? = value else { return nil }
        var copies: [JSON] = []
        for guest in guests {
            var copy: [String: JSON] = [:]
            for key in ["email", "optional", "displayName"] { copy[key] = guest[key] }
            copies.append(.object(copy))
        }
        return .array(copies)
    }

    static func duplicated(_ source: [String: JSON]) -> [String: JSON] {
        var body = source.filter { copied.contains($0.key) }
        if let kind = source["eventType"]?.string, ["focusTime", "outOfOffice", "workingLocation"].contains(kind) { body["eventType"] = .string(kind) }
        if let guests = guestMembership(source["attendees"]) { body["attendees"] = guests }
        if source["hangoutLink"] != nil { body["conferenceData"] = newMeet }
        if source["extendedProperties"]?["shared"]?[Zoom.property]?.string != nil, let place = source["location"]?.string { body["location"] = .string(MeetingLink.remove(from: place)) }
        return body
    }

    static var newMeet: JSON {
        ["createRequest": ["requestId": .string(UUID().uuidString), "conferenceSolutionKey": ["type": .string("hangoutsMeet")]]]
    }

    static func earlierInstances(before slot: Date, from listed: [Event], exceptions: [Event], in zone: TimeZone) -> [Event] {
        var seen: Set<String> = []
        var result: [Event] = []
        for item in listed + exceptions
        where item.status != "cancelled" && (item.originalStartTime ?? item.start).instant(in: zone) < slot && seen.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }
}

extension Event.Time {
    var wire: JSON {
        if case .day(let day) = self { return ["date": .string(day.text), "dateTime": .null, "timeZone": .null] }
        return Self.wire(instant(in: .gmt), in: zone ?? .gmt)
    }

    static func wire(_ date: Date, in zone: TimeZone) -> JSON {
        let wall = Calendar.gregorian(zone)
        let firstMatch = wall.date(from: wall.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date))!
        let repeated = date.timeIntervalSince(firstMatch) >= 1
        return ["dateTime": .string(date.formatted(.iso8601)), "timeZone": .string(repeated ? "UTC" : zone.identifier), "date": .null]
    }
}
