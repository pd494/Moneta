import Foundation

package enum Scope: String {
    case this, following, all
}

extension Moneta {
    func editFollowing(_ instance: Event, in calendar: String, _ edit: EventEdit) async throws -> Event? {
        guard let tail = try await split(instance, in: calendar) else { return nil }
        var edit = edit
        edit.count = edit.count.map { $0 + tail.skipped }
        var body = try await google("GET", "calendars/\(segment(calendar))/events/\(segment(tail.series.id))", as: [String: JSON].self)
        body["id"] = nil
        body["iCalUID"] = nil
        body["start"] = moved(tail.series.start, byDays: tail.days)
        body["end"] = moved(tail.series.end, byDays: tail.days)
        body["recurrence"] = try JSON(tail.new)
        let created = try await call("POST", calendar, body: .object(body), write: true, notify: edit.notify)
        do {
            try await setRecurrence(tail.old, of: tail.series, in: calendar, notify: edit.notify)
            let edited = try await applyToSeries(edit, dragged: instance, onto: created, in: calendar)
            let timeChanged = [edited.start, edited.end].map { $0.instant(in: .gmt) } != [created.start, created.end].map { $0.instant(in: .gmt) }
            guard created.hangoutLink != nil, timeChanged else { return edited }
            return try await call("PATCH", calendar, "/\(segment(edited.id))", body: ["conferenceData": newMeet], write: true, notify: edit.notify)
        } catch {
            try? await setRecurrence(tail.series.recurrence ?? [], of: tail.series, in: calendar)
            try? await deleteEvent(created.id, in: calendar)
            throw error
        }
    }

    func setRecurrence(_ rules: [String], of series: Event, in calendar: String, notify: Notify = .none) async throws {
        _ = try await call("PATCH", calendar, "/\(segment(series.id))", body: ["recurrence": try JSON(rules)], write: true, notify: notify)
    }

    func applyToSeries(_ edit: EventEdit, dragged instance: Event, onto series: Event, in calendar: String) async throws -> Event {
        let zone = try await timeZone(series.start.zone)
        let endZone = series.end.zone ?? zone
        let slot = (instance.originalStartTime ?? instance.start).instant(in: zone)
        let seriesStart = series.start.instant(in: zone)
        let seriesEnd = series.end.instant(in: endZone)
        var edit = edit
        if edit.recurrence != nil || edit.start != nil { edit.anchor = edit.start ?? slot }
        let moves = edit.start != nil || edit.allDay != nil || edit.startZone != nil
        if moves {
            for item in try await instances(of: series.id, in: calendar) where item.status == "cancelled" {
                edit.excluding.append(item.originalStartTime!.instant(in: zone))
            }
        }
        edit.start = edit.start.map { shifted(seriesStart, from: slot, to: $0, in: edit.startZone ?? zone) }
        edit.end = edit.end.map { shifted(seriesEnd, from: slot + seriesEnd.timeIntervalSince(seriesStart), to: $0, in: endZone) }
        let patched = try await patch(series, in: calendar, edit)
        if moves {
            for covered in try await instances(of: series.id, in: calendar) where covered.status == "cancelled" {
                _ = try await call("PATCH", calendar, "/\(segment(covered.id))", body: ["status": .string("confirmed")], write: true)
            }
        }
        return patched
    }

    func split(_ instance: Event, in calendar: String) async throws -> (series: Event, old: [String], new: [String], days: Int, skipped: Int)? {
        guard let id = instance.recurringEventId, let slot = instance.originalStartTime else { return nil }
        let series = try await event(id, in: calendar)
        let zone = try await timeZone(series.start.zone)
        let at = slot.instant(in: zone)
        let start = series.start.instant(in: zone)
        if at == start { return nil }
        var before: [Date] = []
        var cancelled: [Date] = []
        for item in try await instances(of: id, in: calendar) {
            let original = item.originalStartTime!.instant(in: zone)
            if original < at {
                before.append(original)
            } else if item.status == "cancelled" {
                cancelled.append(original)
            }
        }
        let local = Calendar.gregorian(zone)
        func clock(_ date: Date) -> DateComponents { local.dateComponents([.hour, .minute], from: date) }
        var skipped: [Date] = []
        if clock(at) != clock(start), let previous = before.max() { skipped = [previous] }
        let lines = series.recurrence ?? []
        let placement = Placement(start: start, zone: zone, allDay: series.start.isDay)
        let kept = before.count + excludedDates(lines, in: zone).count { $0 >= start && $0 < at }
        var ending = EventEdit()
        var restarting = EventEdit()
        restarting.excluding = skipped + cancelled
        if let total = countOf(lines) {
            ending.count = kept
            restarting.count = total - kept + skipped.count
        } else {
            ending.until = at
        }
        let old = try editRules(lines, from: placement, to: placement, ending).lines
        let new = try editRules(lines, from: placement, to: placement, restarting).lines
        return (series, old, new, local.days(from: start, to: skipped.first ?? at), skipped.count)
    }

    func instances(of id: String, in calendar: String) async throws -> [Event] {
        try await googleList("calendars/\(segment(calendar))/events/\(segment(id))/instances", query: ["showDeleted": "true", "maxResults": "2500"], as: Event.self)
    }
}

private func moved(_ time: Event.Time, byDays days: Int) -> JSON {
    let zone = time.zone ?? .gmt
    let start = time.instant(in: zone)
    let date = Calendar.gregorian(.gmt).adding(days: days, to: Placement(start: start, zone: zone, allDay: time.isDay).wall(start))
    if time.isDay { return ["date": .string(date.formatted(.iso8601.year().month().day()))] }
    return ["dateTime": .string(String(date.formatted(.iso8601).dropLast())), "timeZone": .string(zone.identifier)]
}
