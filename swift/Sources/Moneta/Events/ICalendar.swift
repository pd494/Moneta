import Foundation

private let partstat: [Event.Response: String] = [.accepted: "ACCEPTED", .declined: "DECLINED", .tentative: "TENTATIVE", .needsAction: "NEEDS-ACTION"]

private struct Line {
    let raw: String
    let name: String
    let parameters: [String: String]
    let value: String

    init(_ raw: String) {
        self.raw = raw
        var quoted = false
        var colon = raw.endIndex
        var head = [""]
        for index in raw.indices {
            if raw[index] == "\"" { quoted.toggle() }
            if raw[index] == ":" && !quoted {
                colon = index
                break
            }
            if raw[index] == ";" && !quoted { head.append("") } else { head[head.count - 1].append(raw[index]) }
        }
        name = head[0].uppercased()
        var parameters: [String: String] = [:]
        for part in head.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { parameters[pair[0].uppercased()] = pair[1].trimmingCharacters(in: ["\""]) }
        }
        self.parameters = parameters
        value = colon == raw.endIndex ? "" : String(raw[raw.index(after: colon)...])
    }

    var isDay: Bool { parameters["VALUE"] == "DATE" || value.count == 8 }

    var text: String {
        var text = ""
        var escaped = false
        for character in value {
            if escaped {
                text.append(character == "n" || character == "N" ? "\n" : character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                text.append(character)
            }
        }
        return text
    }
}

package func parseICalendar(_ text: String, defaultZone: TimeZone) throws -> [JSON] {
    var lines: [String] = []
    for line in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n") {
        if line.first == " " || line.first == "\t", !lines.isEmpty {
            lines[lines.count - 1] += line.dropFirst()
        } else {
            lines.append(String(line))
        }
    }
    var events: [JSON] = []
    var properties: [Line]?
    var alarm: [Line]?
    var alarms: [[Line]] = []
    for raw in lines {
        let line = Line(raw)
        switch (line.name, line.value.uppercased()) {
        case ("BEGIN", "VEVENT"):
            properties = []
            alarms = []
        case ("END", "VEVENT"):
            if let properties { events.append(try eventBody(properties, alarms: alarms, defaultZone: defaultZone)) }
            properties = nil
            alarms = []
        case ("BEGIN", "VALARM"): alarm = []
        case ("END", "VALARM"):
            alarms.append(alarm ?? [])
            alarm = nil
        default:
            if alarm != nil { alarm?.append(line) } else { properties?.append(line) }
        }
    }
    return events
}

private func person(_ line: Line) -> [String: JSON] {
    let prefix = line.value.prefix(7).lowercased() == "mailto:" ? 7 : 0
    var person: [String: JSON] = ["email": .string(String(line.value.dropFirst(prefix)))]
    if let name = line.parameters["CN"] { person["displayName"] = .string(name) }
    return person
}

private func reminder(_ alarm: [Line], start: Date, end: Date, defaultZone: TimeZone) -> Reminder? {
    guard let trigger = alarm.first(where: { $0.name == "TRIGGER" }) else { return nil }
    var offset: TimeInterval
    if trigger.parameters["VALUE"] == "DATE-TIME" {
        offset = instant(trigger, defaultZone: defaultZone).timeIntervalSince(start)
    } else {
        let length = duration(String(trigger.value.drop { $0 == "-" || $0 == "+" }))
        offset = TimeInterval(length.day! * 86400 + length.hour! * 3600 + length.minute! * 60 + length.second!)
        if trigger.value.hasPrefix("-") { offset = -offset }
        if trigger.parameters["RELATED"]?.uppercased() == "END" { offset += end.timeIntervalSince(start) }
    }
    guard offset <= 0 else { return nil }
    let method = alarm.first { $0.name == "ACTION" }?.value.uppercased() == "EMAIL" ? "email" : "popup"
    return Reminder(argument: "\(method):\(Int(-offset / 60))")
}

private func eventBody(_ properties: [Line], alarms: [[Line]], defaultZone: TimeZone) throws -> JSON {
    for line in properties {
        if let id = line.parameters["TZID"], TimeZone(identifier: id) == nil {
            throw HTTPError(400, "unknown time zone \"\(id)\" in the .ics file. Nothing was imported.")
        }
    }
    func first(_ name: String) -> Line? { properties.first { $0.name == name } }
    var body: [String: JSON] = ["iCalUID": .string(first("UID")?.value ?? UUID().uuidString)]
    for (name, key) in [("SUMMARY", "summary"), ("DESCRIPTION", "description"), ("LOCATION", "location")] {
        if let line = first(name) { body[key] = .string(line.text) }
    }
    let recurrence = properties.filter { ["RRULE", "RDATE", "EXDATE"].contains($0.name) }.map { JSON.string($0.raw) }
    if !recurrence.isEmpty { body["recurrence"] = .array(recurrence) }
    if let original = first("RECURRENCE-ID") { body["originalStartTime"] = time(original, defaultZone: defaultZone) }
    if first("STATUS")?.value.uppercased() == "CANCELLED" { body["status"] = .string("cancelled") }
    var guests: [JSON] = []
    for line in properties where line.name == "ATTENDEE" {
        var guest = person(line)
        if line.parameters["ROLE"]?.uppercased() == "OPT-PARTICIPANT" { guest["optional"] = .bool(true) }
        if let answer = partstat.first(where: { $0.value == line.parameters["PARTSTAT"]?.uppercased() })?.key { guest["responseStatus"] = .string(answer.rawValue) }
        guests.append(.object(guest))
    }
    if !guests.isEmpty { body["attendees"] = .array(guests) }
    guard let start = first("DTSTART") else { throw HTTPError(400, "an event in the .ics file has no DTSTART. Nothing was imported.") }
    body["start"] = time(start, defaultZone: defaultZone)
    let startDate = instant(start, defaultZone: defaultZone)
    var endDate: Date
    if let end = first("DTEND") {
        body["end"] = time(end, defaultZone: defaultZone)
        endDate = instant(end, defaultZone: defaultZone)
    } else {
        let length = first("DURATION").map { duration($0.value) } ?? DateComponents(day: start.isDay ? 1 : 0)
        body["end"] = time(start, defaultZone: defaultZone, adding: length)
        endDate = Calendar.gregorian(.gmt).date(byAdding: length, to: startDate)!
    }
    var overrides: [Reminder] = []
    for alarm in alarms where overrides.count < 5 {
        if let reminder = reminder(alarm, start: startDate, end: endDate, defaultZone: defaultZone) { overrides.append(reminder) }
    }
    if !overrides.isEmpty { body["reminders"] = ["useDefault": .bool(false), "overrides": try JSON(overrides)] }
    return .object(body)
}

private func duration(_ text: String) -> DateComponents {
    var length = DateComponents(day: 0, hour: 0, minute: 0, second: 0)
    var number = 0
    for character in text {
        if let digit = character.wholeNumberValue {
            number = number * 10 + digit
            continue
        }
        switch character {
        case "W": length.day! += number * 7
        case "D": length.day! += number
        case "H": length.hour = number
        case "M": length.minute = number
        case "S": length.second = number
        default: break
        }
        number = 0
    }
    return length
}

private func components(_ value: String) -> DateComponents {
    func number(_ offset: Int, _ count: Int) -> Int { Int(value.dropFirst(offset).prefix(count)) ?? 0 }
    return DateComponents(year: number(0, 4), month: number(4, 2), day: number(6, 2), hour: number(9, 2), minute: number(11, 2), second: number(13, 2))
}

private func instant(_ line: Line, defaultZone: TimeZone) -> Date {
    let zone = line.value.hasSuffix("Z") ? TimeZone.gmt : line.parameters["TZID"].flatMap { TimeZone(identifier: $0) } ?? defaultZone
    return Calendar.gregorian(zone).date(from: components(line.value))!
}

private func time(_ line: Line, defaultZone: TimeZone, adding length: DateComponents = DateComponents()) -> JSON {
    let value = line.value
    let wall = Calendar.gregorian(.gmt)
    let start = wall.date(from: components(value))!
    let date = wall.date(byAdding: length, to: start)!
    if line.isDay { return ["date": .string(date.formatted(.iso8601.year().month().day()))] }
    let dateTime = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
    if value.hasSuffix("Z") { return ["dateTime": .string(dateTime + "Z"), "timeZone": .string("UTC")] }
    return ["dateTime": .string(dateTime), "timeZone": .string(line.parameters["TZID"] ?? defaultZone.identifier)]
}

package func formatICalendar(_ events: [Event]) -> String {
    var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Moneta//Events//EN"]
    let stamp = Date.now.formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
    var removed: [String: [Event.Time]] = [:]
    for event in events where event.status == "cancelled" {
        if let series = event.recurringEventId, let original = event.originalStartTime { removed[series, default: []].append(original) }
    }
    for event in events where event.status != "cancelled" {
        lines += ["BEGIN:VEVENT", "UID:" + (event.iCalUID ?? event.id), "DTSTAMP:" + stamp]
        lines += [property("DTSTART", event.start), property("DTEND", event.end)]
        if let original = event.originalStartTime { lines.append(property("RECURRENCE-ID", original)) }
        lines += event.recurrence ?? []
        for original in removed[event.id] ?? [] { lines.append(property("EXDATE", original)) }
        for (name, value) in [("SUMMARY", event.summary), ("DESCRIPTION", event.description), ("LOCATION", event.location)] {
            if let value { lines.append("\(name):" + escape(value)) }
        }
        if let guests = event.attendees, let organizer = event.organizer {
            lines.append("ORGANIZER" + name(organizer) + ":mailto:" + organizer.email)
            for guest in guests {
                let role = guest.optional == true ? "OPT-PARTICIPANT" : "REQ-PARTICIPANT"
                lines.append("ATTENDEE;ROLE=\(role);PARTSTAT=\(partstat[guest.responseStatus ?? .needsAction]!)\(name(guest)):mailto:" + guest.email)
            }
        }
        for reminder in event.reminders?.overrides ?? [] {
            let email = reminder.method == .email
            lines += ["BEGIN:VALARM", "ACTION:" + (email ? "EMAIL" : "DISPLAY"), "DESCRIPTION:" + escape(event.summary ?? "Reminder")]
            if email { lines.append("SUMMARY:" + escape(event.summary ?? "Reminder")) }
            lines += ["TRIGGER:-PT\(reminder.minutes)M", "END:VALARM"]
        }
        lines.append("END:VEVENT")
    }
    lines.append("END:VCALENDAR")
    return lines.map { fold(printable($0).replacingOccurrences(of: "\n", with: "")) }.joined()
}

private func name(_ person: Event.Attendee) -> String {
    person.displayName.map { ";CN=\"" + $0.replacingOccurrences(of: "\"", with: "") + "\"" } ?? ""
}

private func property(_ name: String, _ time: Event.Time) -> String {
    let local = Date.ISO8601FormatStyle(timeZone: time.zone ?? .gmt).year().month().day().dateSeparator(.omitted)
        .time(includingFractionalSeconds: false).timeSeparator(.omitted)
    switch time {
    case .day(let day): return "\(name);VALUE=DATE:" + day.text.replacingOccurrences(of: "-", with: "")
    case .moment(let date, nil): return "\(name):" + date.formatted(local) + "Z"
    case .moment(let date, let zone?): return "\(name);TZID=\(zone):" + date.formatted(local)
    }
}

private func escape(_ text: String) -> String {
    var escaped = ""
    for character in printable(text) {
        switch character {
        case "\\", ";", ",": escaped += "\\" + String(character)
        case "\n": escaped += "\\n"
        default: escaped.append(character)
        }
    }
    return escaped
}

private func fold(_ line: String) -> String {
    var folded = ""
    var width = 0
    for character in line {
        let size = String(character).utf8.count
        if width + size > 74 {
            folded += "\r\n "
            width = 1
        }
        folded.append(character)
        width += size
    }
    return folded + "\r\n"
}
