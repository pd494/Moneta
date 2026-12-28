import Foundation

private let pageSize = "500"
private let longestView = 1825
private let missing = [
    "import": "importing events is", "quickAdd": "adding an event from a sentence is", "clear": "clearing a calendar is",
    "calendarList": "following a calendar by its address is",
]

struct Outlook: CalendarService {
    let backend: Backend
    let graph: Graph

    func answer<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: JSON?, as type: T.Type) async throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: JSONEncoder().encode(await reply(to: method, path, query: query, body: body)))
    }

    func reply(to method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil) async throws -> JSON {
        var parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        let names = parts
        for index in [1, 3] where parts.indices.contains(index) && (parts[0] == "calendars" || index == 3) { parts[index] = "*" }
        func name(_ index: Int) -> String { names[index] }
        let fields = body?.fields ?? [:]
        let notify = query["sendUpdates"].map { $0 == "none" ? Notify.none : .all } ?? .none

        switch method + " " + parts.joined(separator: "/") {
        case "GET colors": return OutlookCalendar.palette
        case "GET users/me/settings":
            return Self.items(try ["timezone", "weekStart", "autoAddHangouts", "defaultEventLength"].map(OutlookCalendar.setting))
        case "GET users/me/settings/*": return try OutlookCalendar.setting(name(3))
        case "GET users/me/calendarList": return Self.items(try await graph.all("me/calendars").map(OutlookCalendar.entry))
        case "GET users/me/calendarList/*": return OutlookCalendar.entry(try await graph.call("GET", Self.calendar(name(3))))
        case "PATCH users/me/calendarList/*": return try await editCalendar(name(3), fields)
        case "POST calendars": return OutlookCalendar.entry(try await graph.call("POST", "me/calendars", body: OutlookCalendar.body(fields)))
        case "PATCH calendars/*": return try await editCalendar(name(1), fields)
        case "DELETE calendars/*": return try await graph.call("DELETE", Self.calendar(name(1)))
        case "GET calendars/*/acl":
            return Self.items(try await graph.all(Self.calendar(name(1)) + "/calendarPermissions").map(OutlookCalendar.sharingRule))
        case "POST calendars/*/acl":
            let permission = try OutlookCalendar.permission(body ?? .null)
            return OutlookCalendar.sharingRule(try await graph.call("POST", Self.calendar(name(1)) + "/calendarPermissions", body: permission))
        case "DELETE calendars/*/acl/*": return try await unshare(name(1), from: name(3))
        case "POST freeBusy": return try await freeBusy(fields)
        case "GET calendars/*/events": return Self.items(try await list(name(1), query))
        case "POST calendars/*/events": return try await insert(fields, in: name(1), notify: notify)
        case "GET calendars/*/events/*": return try await event(name(3), in: name(1)).google
        case "PATCH calendars/*/events/*": return try await patch(name(3), in: name(1), fields, notify: notify)
        case "DELETE calendars/*/events/*": return try await delete(name(3), in: name(1), notify: notify)
        case "GET calendars/*/events/*/instances":
            return Self.items(try await instances(of: name(3), in: name(1), from: query["timeMin"], to: query["timeMax"]).map { try $0.google })
        case "POST calendars/*/events/*/move": return try await move(name(3), from: name(1), to: query["destination"] ?? "primary")
        default: throw OutlookEventBody.unsupported(names.last.flatMap { missing[$0] } ?? "\(method) \(path) is")
        }
    }

    private static func items(_ items: [JSON]) -> JSON { ["items": .array(items)] }

    private static func calendar(_ id: String) -> String { id == "primary" ? "me/calendar" : "me/calendars/\(segment(id))" }

    private static func event(_ id: String, in calendar: String) -> String { "\(Self.calendar(calendar))/events/\(segment(id))" }

    private func editCalendar(_ id: String, _ fields: [String: JSON]) async throws -> JSON {
        let body = try OutlookCalendar.body(fields)
        return OutlookCalendar.entry(try await graph.call(body.fields.isEmpty ? "GET" : "PATCH", Self.calendar(id), body: body.fields.isEmpty ? nil : body))
    }

    private func unshare(_ calendar: String, from rule: String) async throws -> JSON {
        let path = Self.calendar(calendar) + "/calendarPermissions"
        guard let permission = try await graph.all(path).first(where: { OutlookCalendar.sharingRule($0)["id"]?.string == rule }), let id = permission["id"]?.string else {
            throw HTTPError(404, "the calendar is not shared with \(rule)", provider: "Outlook")
        }
        return try await graph.call("DELETE", "\(path)/\(segment(id))")
    }

    private func freeBusy(_ fields: [String: JSON]) async throws -> JSON {
        guard let from = fields["timeMin"]?.string, let to = fields["timeMax"]?.string else { throw HTTPError(400, "free time needs a start and an end") }
        var calendars: [String: JSON] = [:]
        for id in fields["items"]?.list.compactMap({ $0["id"]?.string }) ?? [] {
            do {
                calendars[id] = ["busy": .array(Self.busy(try await id.contains("@") ? schedule(of: id, from, to) : view(id, from, to)))]
            } catch let error as HTTPError where [400, 403, 404].contains(error.status) {
                calendars[id] = ["busy": .array([]), "errors": .array([["reason": .string(error.reason ?? "notFound")]])]
            }
        }
        return ["calendars": .object(calendars)]
    }

    private func schedule(of address: String, _ from: String, _ to: String) async throws -> [JSON] {
        func time(_ text: String) -> JSON { ["dateTime": .string(String(text.prefix(19))), "timeZone": .string("UTC")] }
        let body: JSON = ["schedules": .array([.string(address)]), "startTime": time(from), "endTime": time(to)]
        let schedule = try await graph.call("POST", "me/calendar/getSchedule", body: body)["value"]?[0]
        if let error = schedule?["error"] { throw HTTPError(404, error["message"]?.string ?? "no schedule", reason: error["responseCode"]?.string, provider: "Outlook") }
        return schedule?["scheduleItems"]?.list ?? []
    }

    static func busy(_ items: [JSON]) -> [JSON] {
        items.compactMap { item in
            guard !["free", "workingElsewhere"].contains((item["showAs"] ?? item["status"])?.string), item["isCancelled"] != .bool(true),
                let start = OutlookEvent.instant(item["start"]), let end = OutlookEvent.instant(item["end"])
            else { return nil }
            return ["start": .string(start.formatted(.iso8601)), "end": .string(end.formatted(.iso8601))]
        }
    }

    private func view(_ calendar: String, _ from: String, _ to: String) async throws -> [JSON] {
        try await graph.all(
            Self.calendar(calendar) + "/calendarView",
            query: ["startDateTime": from, "endDateTime": to, "$top": pageSize, "$expand": KeptFields.expand])
    }

    private func list(_ calendar: String, _ query: [String: String]) async throws -> [JSON] {
        guard query["syncToken"] == nil else { throw HTTPError(410, "Outlook calendars are read in full", provider: "Outlook") }
        let shared = try query["sharedExtendedProperty"].map(KeptFields.filter)
        var found: [JSON]
        if query["singleEvents"] == "true" {
            let (from, to) = try Self.window(from: query["timeMin"], to: query["timeMax"])
            let email = try await graph.email()
            found = try await view(calendar, from, to).map { try OutlookEvent(raw: $0, email: email).google }
        } else {
            var filter = ["$top": pageSize, "$expand": KeptFields.expand]
            filter["$filter"] = query["iCalUID"].map { "iCalUId eq '\($0.replacingOccurrences(of: "'", with: "''"))'" } ?? shared?.query
            let events = try await graph.all(Self.calendar(calendar) + "/events", query: filter)
            found = try await withOccurrences(events, in: calendar)
        }
        if let shared { found = found.filter { $0["extendedProperties"]?["shared"]?[shared.name]?.string == shared.value } }
        if let text = query["q"] {
            found = found.filter { event in
                let guests = (event["attendees"]?.list ?? []).flatMap { [$0["email"], $0["displayName"]] }
                return ([event["summary"], event["description"], event["location"]] + guests).contains { $0?.string?.localizedStandardContains(text) == true }
            }
        }
        return found
    }

    private static func window(from: String?, to: String?) throws -> (String, String) {
        func moved(_ text: String, by days: Int) throws -> String {
            Calendar.gregorian(.gmt).adding(days: days, to: try Date(text, strategy: .iso8601)).formatted(.iso8601)
        }
        switch (from, to) {
        case (let from?, let to?): return (from, to)
        case (let from?, nil): return (from, try moved(from, by: longestView))
        case (nil, let to?): return (try moved(to, by: -longestView), to)
        case (nil, nil): throw HTTPError(400, "a list of occurrences needs a start or an end")
        }
    }

    private func withOccurrences(_ events: [JSON], in calendar: String) async throws -> [JSON] {
        let email = try await graph.email()
        let series = events.map { OutlookEvent(raw: $0, email: email) }.filter(\.isMaster)
        let detailed = Dictionary(uniqueKeysWithValues: zip(series.compactMap { $0.raw["id"]?.string }, try await occurrences(of: series, in: calendar)))
        return try events.flatMap { raw in
            let event = OutlookEvent(raw: raw, email: email)
            guard let master = raw["id"]?.string.flatMap({ detailed[$0] }) else { return [try event.google] }
            return try [event.google] + Self.exceptions(of: master).map { try $0.google } + master.cancelledOccurrences.compactMap(master.cancelled)
        }
    }

    private func occurrences(of series: [OutlookEvent], in calendar: String) async throws -> [OutlookEvent] {
        let query = [
            "$select": (["id", "exceptionOccurrences", "cancelledOccurrences"] + OutlookEvent.exceptionFields).joined(separator: ","),
            "$expand": "exceptionOccurrences",
        ]
        let details = try await graph.each(series.map { Self.event($0.raw["id"]?.string ?? "", in: calendar) }, query: query)
        return zip(series, details).map { master, detail in
            let raw = master.raw
                .setting("exceptionOccurrences", to: detail?["exceptionOccurrences"])
                .setting("cancelledOccurrences", to: detail?["cancelledOccurrences"])
            return OutlookEvent(raw: raw, email: master.email)
        }
    }

    private static func exceptions(of master: OutlookEvent) -> [OutlookEvent] {
        (master.raw["exceptionOccurrences"]?.list ?? []).map { exception in
            var raw = exception.setting("iCalUId", to: master.raw["iCalUId"])
            if raw["seriesMasterId"]?.filled == nil { raw = raw.setting("seriesMasterId", to: master.raw["id"]) }
            if raw["originalStart"]?.filled == nil, let slot = raw["occurrenceId"]?.string.flatMap(master.cancelledSlot) {
                raw = raw.setting("originalStart", to: .string(slot.formatted(.iso8601)))
            }
            if raw["singleValueExtendedProperties"] == nil {
                raw = raw.setting("singleValueExtendedProperties", to: master.raw["singleValueExtendedProperties"])
            }
            return OutlookEvent(raw: raw, email: master.email)
        }
    }

    private func event(_ id: String, in calendar: String) async throws -> OutlookEvent {
        let raw = try await graph.call("GET", Self.event(id, in: calendar), query: ["$expand": KeptFields.expand])
        return OutlookEvent(raw: raw, email: try await graph.email())
    }

    private func instances(of id: String, in calendar: String, from: String?, to: String?) async throws -> [OutlookEvent] {
        let (from, to) = try Self.window(from: from, to: to)
        let email = try await graph.email()
        return try await graph.all(
            Self.event(id, in: calendar) + "/instances",
            query: ["startDateTime": from, "endDateTime": to, "$top": pageSize, "$expand": KeptFields.expand]
        ).map { OutlookEvent(raw: $0, email: email) }
    }

    private func saved(_ reply: JSON, _ body: OutlookEventBody) async throws -> OutlookEvent {
        let kept = body.fields["singleValueExtendedProperties"] ?? body.current?.raw["singleValueExtendedProperties"]
        return OutlookEvent(raw: reply.setting("singleValueExtendedProperties", to: kept), email: try await graph.email())
    }

    private func insert(_ fields: [String: JSON], in calendar: String, notify: Notify) async throws -> JSON {
        var body = try OutlookEventBody(fields, current: nil, dayZone: .current)
        if let id = fields["id"]?.string { body.setTransaction(id) }
        try body.requireNotice(notify)
        return try await create(body, in: calendar, cancelled: body.excluded).google
    }

    private func create(_ body: OutlookEventBody, in calendar: String, cancelled: [Date], exceptions: [OutlookEvent] = []) async throws -> OutlookEvent {
        let created = try await saved(graph.call("POST", Self.calendar(calendar) + "/events", body: body.json), body)
        do {
            try await redo(exceptions, cancelled: cancelled, of: created, in: calendar)
        } catch {
            let id = created.raw["id"]?.string ?? ""
            do {
                try await graph.call("DELETE", Self.event(id, in: calendar))
            } catch let deletion {
                throw savedError(error, "Could not delete the incomplete event \(id): \(deletion.localizedDescription)")
            }
            throw error
        }
        return created
    }

    private func patch(_ id: String, in calendar: String, _ fields: [String: JSON], notify: Notify) async throws -> JSON {
        let current = try await event(id, in: calendar)
        if current.isCancelled { throw OutlookEventBody.unsupported("bringing back a cancelled event is") }
        if fields["attendeesOmitted"] == .bool(true) { return try await respond(to: current, id, in: calendar, fields["attendees"]?[0], notify: notify) }

        var body = try OutlookEventBody(fields, current: current, dayZone: .current)
        try body.requireNotice(notify)
        if current.isOnline, let text = body.fields["body"]?["content"]?.string {
            let html = try await graph.call("GET", Self.event(id, in: calendar), query: ["$select": "body"], bodyFormat: .html)
            body.replaceBody(OutlookEvent.meetingBody(text, keepingLinkOf: html["body"]?["content"]?.string ?? ""))
        }

        let resetsOccurrences = current.isMaster && body.fields["recurrence"]?["pattern"] != nil && fields["start"] == nil
        let before = resetsOccurrences ? try await occurrences(of: [current], in: calendar).first : nil
        let exceptions = before.map(Self.exceptions) ?? []
        if notify == .none, current.isOrganizer, exceptions.contains(where: \.hasGuests) { throw OutlookEventBody.wouldMail }
        var event = current
        if !body.fields.isEmpty {
            event = try await saved(graph.call("PATCH", Self.event(id, in: calendar), body: body.json), body)
        }
        let cancelled = body.excluded + (before.map { master in master.cancelledOccurrences.compactMap(master.cancelledSlot) } ?? [])
        try await redo(exceptions, cancelled: cancelled, of: event, in: calendar)
        return try event.google
    }

    private func redo(_ exceptions: [OutlookEvent], cancelled: [Date], of series: OutlookEvent, in calendar: String) async throws {
        let changed = Dictionary(exceptions.compactMap { item in item.slot.map { ($0, item) } }) { $1 }
        let slots = cancelled + changed.keys
        guard let id = series.raw["id"]?.string, let first = slots.min(), let last = slots.max() else { return }
        let master = try series.google.fields
        let utc = Calendar.gregorian(.gmt)
        let found = try await instances(
            of: id, in: calendar, from: utc.adding(days: -1, to: first).formatted(.iso8601), to: utc.adding(days: 2, to: last).formatted(.iso8601))
        for occurrence in found {
            guard let occurrenceID = occurrence.raw["id"]?.string, let slot = occurrence.slot else { continue }
            if cancelled.contains(slot) {
                try await graph.call("DELETE", Self.event(occurrenceID, in: calendar))
            } else if occurrence.raw["type"]?.string == "occurrence", let exception = changed[slot] {
                let wanted = try exception.google.fields
                var fields = RepeatingEvents.overrides(of: wanted, from: master)
                fields["start"] = wanted["start"]
                fields["end"] = wanted["end"]
                let body = try OutlookEventBody(fields, current: occurrence, dayZone: .current)
                try await graph.call("PATCH", Self.event(occurrenceID, in: calendar), body: body.json)
            }
        }
    }

    private func respond(to event: OutlookEvent, _ id: String, in calendar: String, _ mine: JSON?, notify: Notify) async throws -> JSON {
        let actions: [String?: String] = ["accepted": "accept", "declined": "decline", "tentative": "tentativelyAccept"]
        guard let action = actions[mine?["responseStatus"]?.string] else { throw OutlookEventBody.unsupported("taking back an answer is") }
        var body: [String: JSON] = ["sendResponse": .bool(notify != .none)]
        body["comment"] = mine?["comment"]
        try await graph.call("POST", Self.event(id, in: calendar) + "/" + action, body: .object(body))
        let answered = try event.google
        let guests = (answered["attendees"]?.list ?? []).map { guest in
            guest["self"] == .bool(true) ? guest.setting("responseStatus", to: mine?["responseStatus"]).setting("comment", to: mine?["comment"]) : guest
        }
        return answered.setting("attendees", to: .array(guests))
    }

    private func delete(_ id: String, in calendar: String, notify: Notify) async throws -> JSON {
        if notify == .none {
            let event = try await event(id, in: calendar)
            if event.isOrganizer, try await invites(event, in: calendar) { throw OutlookEventBody.wouldMail }
        }
        return try await graph.call("DELETE", Self.event(id, in: calendar))
    }

    private func invites(_ event: OutlookEvent, in calendar: String) async throws -> Bool {
        if event.hasGuests || !event.isMaster { return event.hasGuests }
        return try await occurrences(of: [event], in: calendar).flatMap(Self.exceptions).contains(where: \.hasGuests)
    }

    private func move(_ id: String, from calendar: String, to destination: String) async throws -> JSON {
        let source = try await event(id, in: calendar)
        let master = source.isMaster ? try await occurrences(of: [source], in: calendar).first : nil
        let exceptions = master.map(Self.exceptions) ?? []
        guard !source.hasGuests, !exceptions.contains(where: \.hasGuests), source.isOrganizer, source.raw["hasAttachments"] != .bool(true) else {
            throw OutlookEventBody.unsupported("moving an event with guests or attachments to another calendar is")
        }
        let html = try await graph.call("GET", Self.event(id, in: calendar), query: ["$select": "body"], bodyFormat: .html)
        var body = try OutlookEventBody(source.google.fields, current: nil, dayZone: .current)
        if let text = html["body"], !source.isOnline { body.replaceBody(text) }
        let cancelled = master.map { master in master.cancelledOccurrences.compactMap(master.cancelledSlot) } ?? []
        let copy = try await create(body, in: destination, cancelled: cancelled, exceptions: exceptions)
        try await graph.call("DELETE", Self.event(id, in: calendar))
        return try copy.google
    }
}

extension Outlook {
    init(backend: Backend, account: String) {
        self.init(backend: backend, graph: Graph(backend: backend, account: account))
    }
}
