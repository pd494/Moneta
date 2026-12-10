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
        let created = try await call("POST", calendar, body: .object(body), write: true)
        do {
            try await setRecurrence(tail.old, of: tail.series, in: calendar)
            let edited = try await applyToSeries(edit, dragged: instance, onto: created, in: calendar)
            let moved = [edited.start, edited.end].map { $0.instant(in: .gmt) } != [created.start, created.end].map { $0.instant(in: .gmt) }
            guard moved, created.hangoutLink != nil else { return edited }
            return try await call("PATCH", calendar, "/\(segment(edited.id))", body: ["conferenceData": newMeet], write: true)
        } catch {
            try? await setRecurrence(tail.series.recurrence ?? [], of: tail.series, in: calendar)
            try? await deleteEvent(created.id, in: calendar)
            throw error
        }
    }

    func setRecurrence(_ rules: [String], of series: Event, in calendar: String) async throws {
        _ = try await call("PATCH", calendar, "/\(segment(series.id))", body: ["recurrence": try JSON(rules)], write: true)
    }

    func applyToSeries(_ edit: EventEdit, dragged instance: Event, onto series: Event, in calendar: String) async throws -> Event {
        let zone = try await timeZone(series.start.zone)
        let newZone = edit.startZone ?? zone
        let endZone = series.end.zone ?? zone
        let slot = (instance.originalStartTime ?? instance.start).instant(in: zone)
        let seriesStart = series.start.instant(in: zone)
        let seriesEnd = series.end.instant(in: endZone)
        var edit = edit
        if edit.recurrence != nil || edit.start != nil { edit.anchor = edit.start ?? slot }
        func cancelled() async throws -> [Event] {
            let path = "calendars/\(segment(calendar))/events/\(segment(series.id))/instances"
            return try await googleList(path, query: ["showDeleted": "true", "maxResults": "2500"], as: Event.self).filter { $0.status == "cancelled" }
        }
        let moves = edit.start != nil || edit.allDay != nil || edit.startZone != nil
        if moves { edit.excluding += try await cancelled().map { $0.originalStartTime!.instant(in: zone) } }
        edit.start = edit.start.map { shifted(seriesStart, from: slot, to: $0, in: newZone) }
        edit.end = edit.end.map { shifted(seriesEnd, from: slot + seriesEnd.timeIntervalSince(seriesStart), to: $0, in: endZone) }
        let patched = try await patch(series, in: calendar, edit)
        if moves {
            for covered in try await cancelled() {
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
        let path = "calendars/\(segment(calendar))/events/\(segment(id))/instances"
        for instance in try await googleList(path, query: ["showDeleted": "true", "maxResults": "2500"], as: Event.self) {
            let original = instance.originalStartTime!.instant(in: zone)
            if original < at {
                before.append(original)
            } else if instance.status == "cancelled" {
                cancelled.append(original)
            }
        }
        let calendar = Calendar.gregorian(zone)
        func clock(_ date: Date) -> DateComponents { calendar.dateComponents([.hour, .minute], from: date) }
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
        let days = calendar.days(from: start, to: skipped.first ?? at)
        return (series, old, new, days, skipped.count)
    }
}

private func moved(_ time: Event.Time, byDays days: Int) -> JSON {
    let utc = Calendar.gregorian(.gmt)
    let zone = time.zone ?? .gmt
    let wall = Calendar.gregorian(zone).dateComponents([.year, .month, .day, .hour, .minute, .second], from: time.instant(in: zone))
    let date = utc.adding(days: days, to: utc.date(from: wall)!)
    if time.isDay { return ["date": .string(date.formatted(.iso8601.year().month().day()))] }
    return ["dateTime": .string(String(date.formatted(.iso8601).dropLast())), "timeZone": .string(zone.identifier)]
}
