import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "events")

public enum Scope: String, Codable, Sendable {
    case this, following, all
}

struct SeriesSplit {
    struct Exception {
        let slot: Date
        let item: Event
        let fields: [String: JSON]
        let startDiverged: Bool
        let endDiverged: Bool
    }

    let series: Event
    let earlierRules: [String]?
    let draft: Event
    let raw: [String: JSON]
    let seeded: [String: JSON]
    let exceptions: [Exception]
    let edit: EventEdit

    init(
        series: Event, at slot: Date, instanceID: String, in zone: TimeZone, edit: EventEdit?,
        raw rawMaster: [String: JSON], stored: [(event: Event, raw: [String: JSON])]
    ) throws {
        var cancelled: [Date] = []
        var seeded: [String: JSON] = [:]
        var exceptions: [SeriesSplit.Exception] = []
        var detached: Event?
        let duration = series.duration(in: zone)
        for (item, raw) in stored {
            guard let original = item.originalStartTime?.instant(in: zone), original >= slot else { continue }
            if item.status == "cancelled" {
                cancelled.append(original)
                continue
            }
            let fields = RepeatingEvents.overrides(of: raw, from: rawMaster)
            let moved = item.start.instant(in: zone) != original || item.start.isDay != series.start.isDay
            let startDiverged = moved || item.start.zone != series.start.zone
            let endDiverged = item.duration(in: zone) != duration || item.end.zone != series.end.zone
            if item.id == instanceID {
                seeded = fields
                detached = item
                continue
            }
            if slot > series.start.instant(in: zone), !fields.isEmpty || startDiverged || endDiverged {
                exceptions.append(.init(slot: original, item: item, fields: fields, startDiverged: startDiverged, endDiverged: endDiverged))
            }
        }

        var changes = edit ?? EventEdit()
        if let detached, edit != nil {
            changes.inheritTime(from: detached, slot: slot, series: series, in: zone)
        }
        let placement = Placement(start: series.start.instant(in: zone), zone: zone, allDay: series.start.isDay)
        let restarts = changes.start != nil || changes.recurrence != nil || changes.every != nil || changes.days != nil
        let rules = try RepeatRules(lines: series.recurrence ?? [], placement: placement).split(at: slot, cancelled: cancelled, moving: restarts)
        changes.count = changes.count.map { $0 + rules.skippedCount }
        if changes.ends == RepeatEnd(rules: series.recurrence ?? [], in: zone) {
            changes.ends = RepeatEnd(rules: rules.following, in: zone)
        } else if case .after(let count) = changes.ends {
            changes.ends = .after(count + rules.skippedCount)
        }
        self.series = series
        earlierRules = rules.earlier
        raw = rawMaster.merging(seeded) { _, override in override }
        var base = seeded.isEmpty ? series : try Event(raw)
        base.calendar = series.calendar
        draft = base.starting(at: rules.start, in: zone, rules: rules.following)
        self.edit = changes
        self.seeded = seeded
        self.exceptions = exceptions.sorted { $0.slot < $1.slot }
    }

    var earlier: Event? {
        guard let earlierRules else { return nil }
        var earlier = series
        earlier.recurrence = earlierRules
        return earlier
    }

    func retained(on series: Event, changed: Set<String>, zone: TimeZone) throws -> [Date: [String: JSON]] {
        guard let last = exceptions.last, let rules = series.recurrence, !rules.isEmpty else { return [:] }
        var slots = series.slots(through: last.slot, in: zone)
        slots.subtract(RepeatRules.dateLines("EXDATE", in: rules, zone: zone))

        var pending: [Date: [String: JSON]] = [:]
        for exception in exceptions where slots.contains(exception.slot) {
            guard exception.item.originalStartTime?.isDay == series.start.isDay else { continue }
            guard pending[exception.slot] == nil else { throw HTTPError(409, "ambiguous exception") }
            pending[exception.slot] = fields(for: exception, on: series, changed: changed, zone: zone)
        }
        return pending
    }

    private func fields(for exception: Exception, on newSeries: Event, changed: Set<String>, zone: TimeZone) -> [String: JSON] {
        var fields = exception.fields.filter { !changed.contains($0.key) }
        guard edit.start == nil, edit.allDay == nil, edit.startZone == nil else { return fields }

        let item = exception.item
        let endChanged = edit.end != nil || edit.length != nil || edit.keepEnd || edit.endZone != nil
        if endChanged {
            let keepEndZone = item.end.zone != series.end.zone && edit.endZone == nil
            guard exception.startDiverged || keepEndZone else { return fields }
            fields["end"] = rebasedEnd(of: item, to: newSeries, endZone: edit.endZone, defaultZone: zone)
        } else {
            guard exception.startDiverged || exception.endDiverged else { return fields }
            fields["end"] = item.end.wire
        }
        fields["start"] = item.start.wire
        return fields
    }

    private func rebasedEnd(of item: Event, to master: Event, endZone: TimeZone?, defaultZone: TimeZone) -> JSON {
        if item.start.isDay != master.start.isDay { return item.end.wire }
        if item.start.isDay {
            let local = Calendar.gregorian(defaultZone)
            let days = local.days(from: master.start.instant(in: defaultZone), to: master.end.instant(in: defaultZone))
            let end = local.adding(days: days, to: item.start.instant(in: defaultZone))
            return Event.Time.day(local.dateComponents([.year, .month, .day], from: end)).wire
        }
        let length = master.end.instant(in: .gmt).timeIntervalSince(master.start.instant(in: .gmt))
        return Event.Time.wire(item.start.instant(in: .gmt) + length, in: endZone ?? item.end.zone ?? item.start.zone ?? defaultZone)
    }
}

extension Event {
    func slots(through last: Date?, in zone: TimeZone) -> Set<Date> {
        guard let last, let recurrence, !recurrence.isEmpty else { return [] }
        let placement = Placement(start: start.instant(in: zone), zone: zone, allDay: start.isDay)
        return RepeatRules(lines: recurrence, placement: placement).occurrences(through: last)
    }

    func duration(in zone: TimeZone) -> Int {
        let from = start.instant(in: zone)
        let to = end.instant(in: zone)
        if start.isDay { return Calendar.gregorian(zone).days(from: from, to: to) }
        return Int(to.timeIntervalSince(from))
    }

    func starting(at date: Date, in zone: TimeZone, rules: [String]) -> Event {
        var draft = self
        let length = duration(in: zone)
        if start.isDay {
            let local = Calendar.gregorian(zone)
            let last = local.adding(days: length, to: date)
            draft.start = .day(local.dateComponents([.year, .month, .day], from: date))
            draft.end = .day(local.dateComponents([.year, .month, .day], from: last))
        } else {
            draft.start = .moment(date, zone: zone.identifier)
            draft.end = .moment(date + TimeInterval(length), zone: (end.zone ?? zone).identifier)
        }
        draft.recurrence = rules
        return draft
    }
}

private extension EventEdit {
    mutating func inheritTime(from item: Event, slot: Date, series: Event, in zone: TimeZone) {
        let changedType = item.start.isDay != series.start.isDay
        let itemStart = item.start.instant(in: zone)
        if start == nil, itemStart != slot || changedType { start = itemStart }
        if startZone == nil, item.start.zone != series.start.zone { startZone = item.start.zone }
        if endZone == nil, item.end.zone != series.end.zone { endZone = item.end.zone }
        if allDay == nil, changedType { allDay = item.start.isDay }
        if keepEnd {
            end = item.end.instant(in: zone)
            return
        }
        guard end == nil, length == nil, allDay == nil || allDay == item.start.isDay else { return }
        let duration = item.duration(in: zone)
        guard changedType || duration != series.duration(in: zone) else { return }
        let newStart = start ?? itemStart
        if item.start.isDay {
            end = Calendar.gregorian(zone).adding(days: duration, to: newStart)
        } else {
            end = newStart + TimeInterval(duration)
        }
    }
}

struct RepeatingEvents {
    let events: Events

    func editFollowing(_ instance: Event, of seriesID: String, in calendar: String, _ edit: EventEdit) async throws -> Event {
        let destination = edit.calendar ?? calendar
        var cloneID = edit.id
        var shortened: Event?
        do {
            let split = try await split(instance, of: seriesID, in: calendar, edit)
            guard let earlierRules = split.earlierRules else {
                return try await applyToSeries(split.edit, dragged: instance, onto: split.series, in: calendar, seeded: split.seeded)
            }
            let (body, changed) = try await newSeriesFields(for: split, startingAt: instance)
            let series = try await saveClone(body, in: destination, notify: edit.notify)
            cloneID = series.id
            try await copyExceptions(from: split, to: series, in: destination, changed: changed)
            shortened = split.series
            try await setRecurrence(earlierRules, of: split.series, in: calendar, notify: edit.notify)
            return series
        } catch {
            let failure = error
            let refused = (failure as? HTTPError).map { $0.status < 500 } == true
            if let series = shortened, !refused {
                do {
                    try await setRecurrence(series.recurrence ?? [], of: series, in: calendar, notify: edit.notify)
                } catch {
                    throw savedError(failure, "Could not restore series \(series.id) in \(calendar): \(error.localizedDescription)")
                }
            }
            if let cloneID {
                do {
                    try await events.removeEventResource(cloneID, in: destination, notify: edit.notify)
                } catch where Events.gone(error) {
                } catch {
                    throw savedError(failure, "Could not delete clone \(cloneID) in \(destination): \(error.localizedDescription)")
                }
            }
            throw failure
        }
    }

    private func saveClone(_ body: [String: JSON], in calendar: String, notify: Notify) async throws -> Event {
        do {
            return try await events.call("POST", calendar, body: .object(body), write: true, notify: notify)
        } catch let error as HTTPError where error.status == 409 {
            guard let id = body["id"]?.string else { throw error }
            var fields = body
            fields["id"] = nil
            fields["status"] = .string("confirmed")
            return try await events.update(id, in: calendar, fields: fields, notify: notify)
        }
    }

    private func newSeriesFields(for split: SeriesSplit, startingAt instance: Event) async throws -> (body: [String: JSON], changed: Set<String>) {
        let draft = split.draft
        let zone = try await events.zone(of: draft.start)
        let edit = Self.seriesEdit(split.edit, dragged: instance, onto: draft, in: zone)
        let changes = try await events.eventFields(of: edit, current: draft)
        let start = draft.start.wire
        let end = draft.end.wire
        var body = Self.clonedMaster(split.raw, start: start, end: end, recurrence: try JSON(draft.recurrence))
        body.merge(changes) { _, new in new }
        if let guests = Events.guestMembership(changes["attendees"]) { body["attendees"] = guests }
        if let id = split.edit.id { body["id"] = .string(id) }
        let timeChanged = body["start"] != start || body["end"] != end
        if draft.hangoutLink != nil, edit.meet != false, timeChanged {
            body["conferenceData"] = Events.newMeet
        }
        return (body, Set(changes.keys))
    }

    private func copyExceptions(from split: SeriesSplit, to series: Event, in calendar: String, changed: Set<String>) async throws {
        guard let first = split.exceptions.first, let last = split.exceptions.last else { return }
        let zone = try await events.zone(of: series.start)
        var pending = try split.retained(on: series, changed: changed, zone: zone)
        guard !pending.isEmpty else { return }

        let local = Calendar.gregorian(zone)
        let from = local.adding(days: -1, to: first.slot)
        let to = local.adding(days: 1, to: last.slot)
        let targets = try await instances(of: series.id, in: calendar, from: from, to: to)
        for target in targets where target.status != "cancelled" {
            let slot = target.originalStartTime ?? target.start
            guard slot.isDay == series.start.isDay, let fields = pending.removeValue(forKey: slot.instant(in: zone)) else { continue }
            if !fields.isEmpty {
                _ = try await events.update(target.id, in: calendar, fields: fields, notify: split.edit.notify)
            }
        }
        guard pending.isEmpty else { throw HTTPError(409, "missing exception target") }
    }

    func setRecurrence(_ rules: [String], of series: Event, in calendar: String, notify: Notify = .none) async throws {
        _ = try await events.update(series.id, in: calendar, fields: ["recurrence": try JSON(rules)], notify: notify)
    }

    static func seriesEdit(_ edit: EventEdit, dragged instance: Event, onto series: Event, in zone: TimeZone) -> EventEdit {
        let slot = (instance.originalStartTime ?? instance.start).instant(in: zone)
        let seriesStart = series.start.instant(in: zone)
        var edit = edit
        let displayed = instance.start.instant(in: zone)
        if edit.start == nil, let end = edit.end, let endZone = edit.startZone, instance.start.isDay, edit.allDay != false {
            let days = Calendar.gregorian(endZone).days(from: instance.start.instant(in: endZone), to: end)
            edit.end = Calendar.gregorian(zone).adding(days: days, to: displayed)
            edit.startZone = nil
        }
        let draggedStart = edit.start ?? displayed
        if let start = edit.start, start != displayed, !instance.start.isDay, edit.allDay != true,
            edit.startZone == nil, !edit.changesDay(of: instance, in: zone) {
            let calendar = Calendar.gregorian(zone)
            edit.start = calendar.adding(days: calendar.days(from: start, to: slot), to: start)
        }
        if let start = edit.start { edit.anchor = start }
        edit.start = edit.start.map { RepeatRules.shifted(seriesStart, from: slot, in: zone, to: $0, in: edit.startZone ?? zone) }
        if let end = edit.end {
            let baseStart = edit.start ?? seriesStart
            if edit.allDay ?? series.start.isDay {
                let endCal = Calendar.gregorian(edit.endZone ?? series.end.zone ?? zone)
                edit.end = endCal.adding(days: endCal.days(from: draggedStart, to: end), to: baseStart)
            } else {
                edit.end = baseStart + end.timeIntervalSince(draggedStart)
            }
        }
        return edit
    }

    func applyToSeries(
        _ edit: EventEdit, dragged instance: Event, onto series: Event, in calendar: String, seeded: [String: JSON] = [:]
    ) async throws -> Event {
        let zone = try await events.zone(of: series.start)
        var edit = Self.seriesEdit(edit, dragged: instance, onto: series, in: zone)
        let moves = edit.start != nil || edit.allDay != nil || edit.startZone != nil
        var oldCancelled: [Date] = []
        var anyChanged = false
        if moves, series.recurrence?.isEmpty == false {
            let exceptions = try await exceptions(of: series, in: calendar)
            let cancelled = exceptions.filter { $0.event.status == "cancelled" }
            anyChanged = cancelled.count < exceptions.count
            let originals = cancelled.map { $0.event.originalStartTime!.instant(in: zone) }
            if let last = originals.max() {
                let slots = series.slots(through: last, in: zone)
                oldCancelled = originals.filter(slots.contains)
                edit.excluding += oldCancelled
            }
        }
        let patched = try await events.patch(series, in: calendar, edit, seeded: seeded)
        let place = patched.calendar ?? calendar
        if anyChanged {
            do {
                try await alignEnds(of: patched, in: place, notify: edit.notify)
            } catch {
                log.error("Lining up the changed occurrences failed: \(error.localizedDescription)")
            }
        }
        if moves, patched.recurrence?.isEmpty == false, let first = oldCancelled.min(), let last = oldCancelled.max() {
            let local = Calendar.gregorian(zone)
            let excluded = Set(RepeatRules.dateLines("EXDATE", in: patched.recurrence ?? [], zone: patched.start.zone ?? zone))
            let window = try await instances(of: patched.id, in: place, from: local.adding(days: -1, to: first), to: local.adding(days: 1, to: last))
            for covered in window where covered.status == "cancelled" {
                guard let original = covered.originalStartTime?.instant(in: zone), oldCancelled.contains(original), !excluded.contains(original) else { continue }
                _ = try await events.update(covered.id, in: place, fields: ["status": .string("confirmed")], notify: edit.notify)
            }
        }
        return patched
    }

    private func alignEnds(of series: Event, in calendar: String, notify: Notify) async throws {
        let zone = try await events.zone(of: series.start)
        for (item, _) in try await exceptions(of: series, in: calendar) where item.status != "cancelled" {
            let start = item.start.instant(in: zone)
            guard item.start.isDay == series.start.isDay, start == item.originalStartTime?.instant(in: zone),
                item.duration(in: zone) != series.duration(in: zone) else { continue }
            _ = try await events.update(item.id, in: calendar, fields: ["end": series.starting(at: start, in: zone, rules: []).end.wire], notify: notify)
        }
    }

    func split(_ instance: Event, of seriesID: String, in calendar: String, _ edit: EventEdit? = nil) async throws -> SeriesSplit {
        guard let slot = instance.originalStartTime else { throw HTTPError(410, "missing original occurrence") }
        let rawMaster = try await events.service.request("GET", "calendars/\(segment(calendar))/events/\(segment(seriesID))", as: [String: JSON].self)
        guard rawMaster["status"]?.string != "cancelled" else { throw HTTPError(410, "the series was deleted") }
        var series = try Event(rawMaster)
        series.calendar = calendar
        let zone = try await events.zone(of: series.start)
        guard slot.isDay == series.start.isDay else { throw HTTPError(410, "invalid occurrence type") }
        let stored = edit == nil ? [] : try await self.exceptions(of: series, in: calendar)
        return try SeriesSplit(series: series, at: slot.instant(in: zone), instanceID: instance.id, in: zone, edit: edit, raw: rawMaster, stored: stored)
    }

    func exceptions(of series: Event, in calendar: String) async throws -> [(event: Event, raw: [String: JSON])] {
        guard let uid = series.iCalUID else { throw HTTPError(400, "missing series UID") }
        let items = try await events.service.list(
            "calendars/\(segment(calendar))/events",
            query: ["iCalUID": uid, "showDeleted": "true", "maxResults": "2500"],
            as: [String: JSON].self)
        return try items.filter { $0["recurringEventId"]?.string == series.id }.map { raw in
            let event = try Event(raw)
            guard event.originalStartTime != nil else { throw HTTPError(410, "missing original occurrence") }
            return (event, raw)
        }
    }

    func instances(of id: String, in calendar: String, from: Date, to: Date) async throws -> [Event] {
        guard from < to else { return [] }
        let calendarYear = Calendar.gregorian(.gmt)
        var cursor = from
        var seen: Set<String> = []
        var result: [Event] = []
        while cursor < to {
            let next = min(calendarYear.date(byAdding: .year, value: 1, to: cursor)!, to)
            let query = [
                "showDeleted": "true", "maxResults": "2500",
                "timeMin": cursor.addingTimeInterval(-1).formatted(.iso8601),
                "timeMax": next.formatted(.iso8601),
            ]
            for raw in try await events.service.list("calendars/\(segment(calendar))/events/\(segment(id))/instances", query: query, as: [String: JSON].self) {
                let item = try Event(raw)
                if seen.insert(item.id).inserted { result.append(item) }
            }
            cursor = next
        }
        return result
    }

    static let overridable = Events.copied.subtracting(["start", "end", "recurrence"]).union(["attendees", "extendedProperties"])

    static func overrides(of item: [String: JSON], from master: [String: JSON]) -> [String: JSON] {
        var result: [String: JSON] = [:]
        for key in overridable {
            let lhs = key == "attendees" ? Events.guestMembership(item[key]) : item[key]
            let rhs = key == "attendees" ? Events.guestMembership(master[key]) : master[key]
            guard lhs != rhs else { continue }
            if let value = lhs {
                result[key] = key == "reminders" && value == ["useDefault": .bool(true)] ? ["useDefault": .bool(true), "overrides": .null] : value
            } else {
                result[key] = switch key {
                case "transparency": .string("opaque")
                case "visibility": .string("default")
                case "summary": .string("")
                case "attendees", "attachments": .array([])
                case "guestsCanModify": .bool(false)
                case "guestsCanInviteOthers", "guestsCanSeeOtherGuests": .bool(true)
                default: .null
                }
            }
        }
        return result
    }

    static func clonedMaster(_ raw: [String: JSON], start: JSON, end: JSON, recurrence: JSON) -> [String: JSON] {
        var body = raw.filter { overridable.contains($0.key) || ["eventType", "conferenceData", "status"].contains($0.key) }
        if let guests = Events.guestMembership(raw["attendees"]) { body["attendees"] = guests }
        body["start"] = start
        body["end"] = end
        body["recurrence"] = recurrence
        return body
    }

}
