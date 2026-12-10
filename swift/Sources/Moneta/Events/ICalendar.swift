import Foundation

private struct Line {
    let raw: String
    let name: String
    let parameters: [String: String]
    let value: String

    init(_ raw: String) {
        self.raw = raw
        var quoted = false
        var colon = raw.endIndex
        for index in raw.indices {
            if raw[index] == "\"" {
                quoted.toggle()
            } else if raw[index] == ":" && !quoted {
                colon = index
                break
            }
        }
        let head = raw[..<colon].split(separator: ";")
        name = head.first?.uppercased() ?? ""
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
    var inAlarm = false
    for raw in lines {
        let line = Line(raw)
        switch (line.name, line.value.uppercased()) {
        case ("BEGIN", "VEVENT"): properties = []
        case ("END", "VEVENT"):
            if let properties { events.append(try eventBody(properties, defaultZone: defaultZone)) }
            properties = nil
        case ("BEGIN", "VALARM"): inAlarm = true
        case ("END", "VALARM"): inAlarm = false
        default: if !inAlarm { properties?.append(line) }
        }
    }
    return events
}

private func eventBody(_ properties: [Line], defaultZone: TimeZone) throws -> JSON {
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
    guard let start = first("DTSTART") else { throw HTTPError(400, "an event in the .ics file has no DTSTART. Nothing was imported.") }
    body["start"] = time(start, defaultZone: defaultZone)
    if let end = first("DTEND") {
        body["end"] = time(end, defaultZone: defaultZone)
    } else {
        let length = first("DURATION").map { duration($0.value) } ?? DateComponents(day: start.isDay ? 1 : 0)
        body["end"] = time(start, defaultZone: defaultZone, adding: length)
    }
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

private func time(_ line: Line, defaultZone: TimeZone, adding length: DateComponents = DateComponents()) -> JSON {
    let value = line.value
    func number(_ offset: Int, _ count: Int) -> Int { Int(value.dropFirst(offset).prefix(count)) ?? 0 }
    let wall = Calendar.gregorian(.gmt)
    let start = wall.date(
        from: DateComponents(year: number(0, 4), month: number(4, 2), day: number(6, 2), hour: number(9, 2), minute: number(11, 2), second: number(13, 2)))!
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
        lines.append("END:VEVENT")
    }
    lines.append("END:VCALENDAR")
    return lines.map { fold(printable($0).replacingOccurrences(of: "\n", with: "")) }.joined()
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
