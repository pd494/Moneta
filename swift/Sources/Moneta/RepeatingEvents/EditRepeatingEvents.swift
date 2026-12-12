import Foundation

package enum Scope: String {
    case this, following, all
}

private let overridable = copied.subtracting(["start", "end", "recurrence"]).union(["attendees", "extendedProperties"])

func overrides(of item: [String: JSON], from master: [String: JSON]) -> [String: JSON] {
    var result: [String: JSON] = [:]
    for key in overridable {
        let lhs = key == "attendees" ? guestMembership(item[key]) : item[key]
        let rhs = key == "attendees" ? guestMembership(master[key]) : master[key]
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

func clonedMaster(_ raw: [String: JSON], start: JSON, end: JSON, recurrence: JSON) -> [String: JSON] {
    var body = raw.filter { overridable.contains($0.key) || ["eventType", "conferenceData", "status"].contains($0.key) }
    if let guests = guestMembership(raw["attendees"]) { body["attendees"] = guests }
    body["start"] = start
    body["end"] = end
    body["recurrence"] = recurrence
    return body
}

struct SplitError: LocalizedError {
    let underlying: any Error
    let note: String

    var errorDescription: String? {
        "\(underlying.localizedDescription)\n\(note)"
    }
}

func savedError(_ error: any Error, _ note: String) -> any Error {
    if let http = error as? HTTPError {
        return HTTPError(http.status, http.message + "\n" + note, reason: http.reason, provider: http.provider)
    }
    return SplitError(underlying: error, note: note)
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

    func fields(for exception: Exception, on newSeries: Event, changed: Set<String>, zone: TimeZone) -> [String: JSON] {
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
            fields["end"] = wire(item.end)
        }
        fields["start"] = wire(item.start)
        return fields
    }
}

private extension Event {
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

extension Moneta {
    func editFollowing(_ instance: Event, in calendar: String, _ edit: EventEdit) async throws -> Event? {
        guard let split = try await split(instance, in: calendar, edit) else { return nil }
        guard let earlierRules = split.earlierRules else {
            return try await applyToSeries(split.edit, dragged: instance, onto: split.series, in: calendar, seeded: split.seeded)
        }

        let destination = edit.calendar ?? calendar
        let (body, changed) = try await newSeriesFields(for: split, startingAt: instance)
        try await setRecurrence(earlierRules, of: split.series, in: calendar, notify: edit.notify)

        var clone: Event?
        do {
            let series = try await call("POST", destination, body: .object(body), write: true, notify: edit.notify)
            clone = series
            try await copyExceptions(from: split, to: series, in: destination, changed: changed)
            return series
        } catch {
            var failure = error
            if let clone {
                do {
                    try await removeEventResource(clone, in: destination, notify: edit.notify)
                } catch {
                    failure = savedError(failure, "Could not delete clone \(clone.id) in \(destination): \(error.localizedDescription)")
                }
            }
            do {
                try await setRecurrence(split.series.recurrence ?? [], of: split.series, in: calendar, notify: edit.notify)
            } catch {
                failure = savedError(failure, "Could not restore series \(split.series.id) in \(calendar): \(error.localizedDescription)")
            }
            throw failure
        }
    }

    private func newSeriesFields(for split: SeriesSplit, startingAt instance: Event) async throws -> (body: [String: JSON], changed: Set<String>) {
        let draft = split.draft
        let zone = try await zone(of: draft.start)
        let edit = seriesEdit(split.edit, dragged: instance, onto: draft, in: zone)
        let changes = try await eventFields(of: edit, current: draft)
        let start = wire(draft.start)
        let end = wire(draft.end)
        var body = clonedMaster(split.raw, start: start, end: end, recurrence: try JSON(draft.recurrence))
        body.merge(split.seeded) { _, new in new }
        body.merge(changes) { _, new in new }
        if let guests = guestMembership(changes["attendees"]) { body["attendees"] = guests }
        let timeChanged = body["start"] != start || body["end"] != end
        if draft.hangoutLink != nil, edit.meet != false, timeChanged {
            body["conferenceData"] = newMeet
        }
        return (body, Set(changes.keys))
    }

    private func copyExceptions(from split: SeriesSplit, to series: Event, in calendar: String, changed: Set<String>) async throws {
        guard let first = split.exceptions.first, let last = split.exceptions.last,
              let rules = series.recurrence, !rules.isEmpty else { return }

        let zone = try await zone(of: series.start)
        let placement = Placement(start: series.start.instant(in: zone), zone: zone, allDay: series.start.isDay)
        var slots = Set([placement.start] + dateLines("RDATE", in: rules, zone: zone))
        for rule in rules where rule.hasPrefix("RRULE:") {
            slots.formUnion(ruleSlots(rule, from: placement, through: last.slot))
        }
        slots.subtract(excludedDates(rules, in: zone))

        var pending: [Date: SeriesSplit.Exception] = [:]
        for exception in split.exceptions where slots.contains(exception.slot) {
            guard exception.item.originalStartTime?.isDay == placement.allDay else { continue }
            guard pending[exception.slot] == nil else { throw HTTPError(409, "ambiguous exception") }
            pending[exception.slot] = exception
        }
        guard !pending.isEmpty else { return }

        let local = Calendar.gregorian(zone)
        let from = local.adding(days: -1, to: first.slot)
        let to = local.adding(days: 1, to: last.slot)
        let targets = try await instances(of: series.id, in: calendar, from: from, to: to)
        for target in targets where target.status != "cancelled" {
            let slot = target.originalStartTime ?? target.start
            guard slot.isDay == placement.allDay, let exception = pending.removeValue(forKey: slot.instant(in: zone)) else { continue }
            let fields = split.fields(for: exception, on: series, changed: changed, zone: zone)
            if !fields.isEmpty {
                _ = try await update(target.id, in: calendar, fields: fields, notify: split.edit.notify)
            }
        }
        guard pending.isEmpty else { throw HTTPError(409, "missing exception target") }
    }

    func setRecurrence(_ rules: [String], of series: Event, in calendar: String, notify: Notify = .none) async throws {
        _ = try await call("PATCH", calendar, "/\(segment(series.id))", body: ["recurrence": try JSON(rules)], write: true, notify: notify)
    }

    private func seriesEdit(_ edit: EventEdit, dragged instance: Event, onto series: Event, in zone: TimeZone) -> EventEdit {
        let slot = (instance.originalStartTime ?? instance.start).instant(in: zone)
        let seriesStart = series.start.instant(in: zone)
        var edit = edit
        if edit.recurrence != nil || edit.start != nil { edit.anchor = edit.start ?? slot }
        let draggedStart = edit.start ?? instance.start.instant(in: zone)
        edit.start = edit.start.map { shifted(seriesStart, from: slot, in: zone, to: $0, in: edit.startZone ?? zone) }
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
        let zone = try await zone(of: series.start)
        let seriesStart = series.start.instant(in: zone)
        var edit = seriesEdit(edit, dragged: instance, onto: series, in: zone)
        let moves = edit.start != nil || edit.allDay != nil || edit.startZone != nil
        var oldCancelled: [Date] = []
        if moves {
            let lines = series.recurrence ?? []
            let rules = lines.filter { $0.hasPrefix("RRULE:") }
            let rdates = Set(dateLines("RDATE", in: lines, zone: zone))
            let placement = Placement(start: seriesStart, zone: zone, allDay: series.start.isDay)
            for (item, _) in try await exceptions(of: series, in: calendar) where item.status == "cancelled" {
                let original = item.originalStartTime!.instant(in: zone)
                if original == seriesStart || rdates.contains(original) || rules.contains(where: { onRule($0, original, from: placement) }) {
                    oldCancelled.append(original)
                    edit.excluding.append(original)
                }
            }
        }
        let patched = try await patch(series, in: calendar, edit, seeded: seeded)
        let place = patched.calendar ?? calendar
        if moves, patched.recurrence?.isEmpty == false, let first = oldCancelled.min(), let last = oldCancelled.max() {
            let local = Calendar.gregorian(zone)
            let excluded = Set(excludedDates(patched.recurrence ?? [], in: patched.start.zone ?? zone))
            for covered in try await instances(of: patched.id, in: place, from: local.adding(days: -1, to: first), to: local.adding(days: 1, to: last))
            where covered.status == "cancelled" && covered.originalStartTime.map({ oldCancelled.contains($0.instant(in: zone)) && !excluded.contains($0.instant(in: zone)) }) == true {
                _ = try await update(covered.id, in: place, fields: ["status": .string("confirmed")], notify: edit.notify)
            }
        }
        return patched
    }

    func split(_ instance: Event, in calendar: String, _ edit: EventEdit? = nil) async throws -> SeriesSplit? {
        guard let id = instance.recurringEventId else { return nil }
        guard let slot = instance.originalStartTime else { throw HTTPError(410, "missing original occurrence") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rawMaster = try await google("GET", "calendars/\(segment(calendar))/events/\(segment(id))", as: [String: JSON].self)
        guard rawMaster["status"]?.string != "cancelled" else { throw HTTPError(410, "the series was deleted") }
        var series = try decoder.decode(Event.self, from: JSONEncoder().encode(rawMaster))
        series.calendar = calendar
        let zone = try await zone(of: series.start)
        let at = slot.instant(in: zone)
        let start = series.start.instant(in: zone)
        let placement = Placement(start: start, zone: zone, allDay: series.start.isDay)
        guard slot.isDay == placement.allDay else { throw HTTPError(410, "invalid occurrence type") }

        var cancelled: [Date] = []
        var seeded: [String: JSON] = [:]
        var exceptions: [SeriesSplit.Exception] = []
        var changes = edit ?? EventEdit()
        let duration = series.duration(in: zone)
        for (item, raw) in try await self.exceptions(of: series, in: calendar) {
            let original = item.originalStartTime!.instant(in: zone)
            guard original >= at else { continue }
            if item.status == "cancelled" {
                cancelled.append(original)
                continue
            }
            guard edit != nil else { continue }
            let fields = overrides(of: raw, from: rawMaster)
            let moved = item.start.instant(in: zone) != original || item.start.isDay != series.start.isDay
            let startDiverged = moved || item.start.zone != series.start.zone
            let endDiverged = item.duration(in: zone) != duration || item.end.zone != series.end.zone
            if item.id == instance.id {
                seeded = fields
                if startDiverged || endDiverged {
                    changes.inheritTime(from: item, slot: original, series: series, in: zone)
                }
                continue
            }
            if at > start, !fields.isEmpty || startDiverged || endDiverged {
                exceptions.append(.init(slot: original, item: item, fields: fields, startDiverged: startDiverged, endDiverged: endDiverged))
            }
        }

        let rules = try splitRules(series.recurrence ?? [], from: placement, at: at, cancelled: cancelled, moving: changes.start != nil)
        let draft = series.starting(at: rules.start, in: zone, rules: rules.following)
        changes.count = changes.count.map { $0 + rules.skippedCount }
        exceptions.sort { $0.slot < $1.slot }
        return SeriesSplit(series: series, earlierRules: rules.earlier, draft: draft, raw: rawMaster, seeded: seeded, exceptions: exceptions, edit: changes)
    }

    func exceptions(of series: Event, in calendar: String) async throws -> [(event: Event, raw: [String: JSON])] {
        guard let uid = series.iCalUID else { throw HTTPError(400, "missing series UID") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = try await googleList(
            "calendars/\(segment(calendar))/events",
            query: ["iCalUID": uid, "showDeleted": "true", "maxResults": "2500"],
            as: [String: JSON].self)
        return try items.filter { $0["recurringEventId"]?.string == series.id }.map { raw in
            let event = try occurrence(raw, decoder: decoder)
            guard event.originalStartTime != nil else { throw HTTPError(410, "missing original occurrence") }
            return (event, raw)
        }
    }

    private func occurrence(_ raw: [String: JSON], decoder: JSONDecoder) throws -> Event {
        var item = raw
        if item["status"]?.string == "cancelled", let slot = item["originalStartTime"] {
            item["start"] = item["start"] ?? slot
            item["end"] = item["end"] ?? slot
        }
        return try decoder.decode(Event.self, from: JSONEncoder().encode(item))
    }

    func instances(of id: String, in calendar: String, from: Date, to: Date) async throws -> [Event] {
        guard from < to else { return [] }
        let calendarYear = Calendar.gregorian(.gmt)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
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
            for raw in try await googleList("calendars/\(segment(calendar))/events/\(segment(id))/instances", query: query, as: [String: JSON].self) {
                let item = try occurrence(raw, decoder: decoder)
                if seen.insert(item.id).inserted { result.append(item) }
            }
            cursor = next
        }
        return result
    }
}

private func rebasedEnd(of item: Event, to master: Event, endZone: TimeZone?, defaultZone: TimeZone) -> JSON {
    if item.start.isDay != master.start.isDay { return wire(item.end) }
    if item.start.isDay {
        let local = Calendar.gregorian(defaultZone)
        let days = local.days(from: master.start.instant(in: defaultZone), to: master.end.instant(in: defaultZone))
        let end = local.adding(days: days, to: item.start.instant(in: defaultZone))
        return wire(.day(local.dateComponents([.year, .month, .day], from: end)))
    }
    let length = master.end.instant(in: .gmt).timeIntervalSince(master.start.instant(in: .gmt))
    return moment(item.start.instant(in: .gmt) + length, in: endZone ?? item.end.zone ?? item.start.zone ?? defaultZone)
}

private func wire(_ time: Event.Time) -> JSON {
    if case .day(let day) = time { return ["date": .string(day.text), "dateTime": .null, "timeZone": .null] }
    return moment(time.instant(in: .gmt), in: time.zone ?? .gmt)
}
