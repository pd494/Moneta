import Foundation

private let weekdayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
private let supportedKeys: Set = ["FREQ", "INTERVAL", "COUNT", "UNTIL", "WKST", "BYDAY", "BYMONTHDAY"]
private let utc = Calendar.gregorian(.gmt)

package enum RepeatPreset: String {
    case daily, weekdays, weekly, monthly, yearly
    case monthlyWeekday = "monthly-weekday"

    package func rule(starting start: Date, in zone: TimeZone) -> String {
        let calendar = Calendar.gregorian(zone)
        let day = calendar.component(.day, from: start)
        let weekday = weekdayCodes[calendar.component(.weekday, from: start) - 1]
        switch self {
        case .daily: return "RRULE:FREQ=DAILY"
        case .weekdays: return "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        case .weekly: return "RRULE:FREQ=WEEKLY;BYDAY=" + weekday
        case .monthly: return "RRULE:FREQ=MONTHLY;BYMONTHDAY=\(day)"
        case .monthlyWeekday: return "RRULE:FREQ=MONTHLY;BYDAY=\((day - 1) / 7 == 4 ? -1 : (day - 1) / 7 + 1)\(weekday)"
        case .yearly: return "RRULE:FREQ=YEARLY"
        }
    }
}

struct Placement {
    var start: Date
    var zone: TimeZone
    var allDay: Bool

    func wall(_ date: Date) -> Date {
        let floating = date + TimeInterval(zone.secondsFromGMT(for: date))
        return allDay ? utc.startOfDay(for: floating) : floating
    }

    func instant(_ wall: Date) -> Date {
        Calendar.gregorian(zone).date(from: utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: wall))!
    }
}

func editRules(_ lines: [String], from old: Placement, to new: Placement, _ edit: EventEdit) throws -> (lines: [String], start: Date) {
    if edit.recurrence?.isEmpty == true { return ([], new.start) }

    var edit = edit
    let rules = edit.recurrence ?? lines.filter { $0.hasPrefix("RRULE:") }
    guard var rule = rules.first.map(parts(of:)) else { throw HTTPError(400, "the event does not repeat", reason: "invalid") }
    let others = lines.filter { !$0.hasPrefix("RRULE:") && !$0.hasPrefix("EXDATE") }
    let excluded = excludedDates(lines, in: old.zone) + edit.excluding

    let oldWall = old.wall(old.start)
    let newWall = new.wall(new.start)
    let days = utc.days(from: oldWall, to: newWall)
    let anchor = new.wall(edit.anchor ?? new.start)
    var months: Int?
    if edit.recurrence == nil {
        if days != 0 {
            guard rule.allSatisfy({ supportedKeys.contains(String($0.prefix { $0 != "=" })) }) else { throw HTTPError(400, "cannot move a series with the repeat rule " + rule.joined(separator: ";"), reason: "invalid") }
            rule = rebased(rule, days: days, from: oldWall, to: anchor)
            let monthly = rule.filter { $0.hasPrefix("BYMONTHDAY=") || $0.hasPrefix("BYDAY=") && $0.contains(where: \.isNumber) }
            if entries("FREQ", in: rule).first == "MONTHLY", monthly.count == 1, !monthly[0].contains(",") {
                months = utc.dateComponents([.month], from: monthStart(utc.adding(days: -days, to: anchor)), to: monthStart(anchor)).month!
            }
        }
        if old.allDay != new.allDay, edit.until == nil, let until = entries("UNTIL", in: rule).first { edit.until = boundary(of: until, in: new) }
    }
    rule = restricted(rule, edit, in: new)

    let timeOfDay = newWall.timeIntervalSince(utc.startOfDay(for: newWall))
    func moved(_ wall: Date) -> Date {
        guard let months else { return newWall + wall.timeIntervalSince(oldWall) }
        let month = utc.date(byAdding: .month, value: months, to: monthStart(wall))!
        let day = (0..<31).map { utc.adding(days: $0, to: month) }.first { hits(rule, on: $0, anchor: anchor) } ?? month
        return day + timeOfDay
    }
    let first = months == nil ? newWall : monthStart(moved(oldWall)) + timeOfDay
    let offset = (0..<1461).first { hits(rule, on: utc.adding(days: $0, to: first), anchor: anchor) } ?? 0
    let startWall = utc.adding(days: offset, to: first)
    let start = startWall == newWall ? new.start : new.instant(startWall)

    var output = ["RRULE:" + rule.joined(separator: ";")] + others
    let slots = Set(excluded.map { new.instant(moved(old.wall($0))) }).sorted()
    if !slots.isEmpty {
        let dates = slots.map { compact($0, allDay: new.allDay, in: new.zone) }
        output.append((new.allDay ? "EXDATE;VALUE=DATE:" : "EXDATE:") + dates.joined(separator: ","))
    }
    return (output, start)
}

func shifted(_ base: Date, from old: Date, to new: Date, in zone: TimeZone) -> Date {
    let place = Placement(start: base, zone: zone, allDay: false)
    return place.instant(place.wall(base) + place.wall(new).timeIntervalSince(place.wall(old)))
}

func countOf(_ lines: [String]) -> Int? {
    let rule = lines.first { $0.hasPrefix("RRULE:") }
    return rule.flatMap { entries("COUNT", in: parts(of: $0)).first }.flatMap { Int($0) }
}

package func excludedDates(_ lines: [String], in zone: TimeZone) -> [Date] {
    var dates: [Date] = []
    for line in lines where line.hasPrefix("EXDATE") {
        let sides = line.split(separator: ":", maxSplits: 1)
        var lineZone = zone
        if let tzid = sides[0].split(separator: ";").first(where: { $0.hasPrefix("TZID=") }) {
            lineZone = TimeZone(identifier: String(tzid.dropFirst(5)))!
        }
        for value in sides[1].split(separator: ",") {
            let number = Int(value.filter(\.isNumber))!
            let parts = value.contains("T") ? components(number / 1_000_000, number % 1_000_000) : components(number)
            dates.append(Calendar.gregorian(value.hasSuffix("Z") ? .gmt : lineZone).date(from: parts)!)
        }
    }
    return dates
}

private func parts(of line: String) -> [String] {
    line.dropFirst(6).split(separator: ";").map(String.init)
}

private func entries(_ key: String, in parts: [String]) -> [String] {
    for part in parts where part.hasPrefix(key + "=") { return part.dropFirst(key.count + 1).split(separator: ",").map(String.init) }
    return []
}

private func restricted(_ parts: [String], _ edit: EventEdit, in new: Placement) -> [String] {
    var parts = parts
    var added: [String] = []
    if edit.count != nil || edit.until != nil { parts.removeAll { $0.hasPrefix("COUNT=") || $0.hasPrefix("UNTIL=") } }
    if edit.every != nil { parts.removeAll { $0.hasPrefix("INTERVAL=") } }
    if let count = edit.count {
        added.append("COUNT=\(count)")
    } else if let until = edit.until {
        let last = new.allDay ? Calendar.gregorian(new.zone).adding(days: -1, to: until) : until - 1
        added.append("UNTIL=" + compact(last, allDay: new.allDay, in: new.zone))
    }
    if let every = edit.every, every > 1 { added.append("INTERVAL=\(every)") }
    parts.insert(contentsOf: added, at: 1)
    if let days = edit.days {
        parts.removeAll { $0.hasPrefix("BYDAY=") }
        parts.append("BYDAY=" + days.joined(separator: ","))
    }
    return parts
}

private func rebased(_ parts: [String], days: Int, from old: Date, to new: Date) -> [String] {
    let (oldDay, newDay) = (utc.component(.day, from: old), utc.component(.day, from: new))
    let length = utc.range(of: .day, in: .month, for: new)!.count

    func weekday(_ entry: String) -> String {
        let ordinal = entry.prefix { "+-0123456789".contains($0) }
        let index = weekdayCodes.firstIndex(of: String(entry.dropFirst(ordinal.count)))!
        let code = weekdayCodes[((index + days) % 7 + 7) % 7]
        if ordinal.isEmpty { return code }
        let week = (newDay - 1) / 7 + 1
        let last = week == 5 && ordinal != "5" || ordinal.hasPrefix("-") && newDay + 7 > length
        return "\(last ? -1 : week)\(code)"
    }
    func monthDay(_ entry: String) -> String {
        Int(entry) == oldDay ? String(newDay) : entry
    }

    return parts.map { part in
        let key = part.prefix { $0 != "=" }
        let values = entries(String(key), in: [part])
        if key == "BYDAY" { return "BYDAY=" + values.map(weekday).joined(separator: ",") }
        if key == "BYMONTHDAY" { return "BYMONTHDAY=" + values.map(monthDay).joined(separator: ",") }
        return part
    }
}

private func boundary(of until: String, in place: Placement) -> Date? {
    guard let number = Int(until) else { return (try? Date(until, strategy: .iso8601.dateSeparator(.omitted).timeSeparator(.omitted)))?.addingTimeInterval(1) }
    return place.instant(utc.adding(days: 1, to: utc.date(from: components(number))!))
}

private func components(_ day: Int, _ time: Int = 0) -> DateComponents {
    DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100, hour: time / 10000, minute: time / 100 % 100)
}

private func monthStart(_ day: Date) -> Date {
    utc.date(from: utc.dateComponents([.year, .month], from: day))!
}

private func hits(_ parts: [String], on day: Date, anchor: Date) -> Bool {
    let date = utc.dateComponents([.month, .day, .weekday], from: day)
    let length = utc.range(of: .day, in: .month, for: day)!.count
    var months = entries("BYMONTH", in: parts).compactMap { Int($0) }
    var monthDays = entries("BYMONTHDAY", in: parts).compactMap { Int($0) }
    let weekdays = entries("BYDAY", in: parts)
    if entries("FREQ", in: parts).first == "YEARLY", weekdays.isEmpty {
        if months.isEmpty { months = [utc.component(.month, from: anchor)] }
        if monthDays.isEmpty { monthDays = [utc.component(.day, from: anchor)] }
    }
    if !months.isEmpty, !months.contains(date.month!) { return false }
    if !monthDays.isEmpty, !monthDays.contains(where: { $0 > 0 ? $0 == date.day! : length + $0 + 1 == date.day! }) { return false }
    return weekdays.isEmpty
        || weekdays.contains { entry in
            let ordinal = entry.prefix { "+-0123456789".contains($0) }
            guard entry.dropFirst(ordinal.count) == weekdayCodes[date.weekday! - 1] else { return false }
            guard let number = Int(ordinal) else { return true }
            return number > 0 ? (date.day! - 1) / 7 + 1 == number : (length - date.day!) / 7 + 1 == -number
        }
}

private func compact(_ date: Date, allDay: Bool, in zone: TimeZone) -> String {
    if allDay { return date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day().dateSeparator(.omitted)) }
    return date.formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
}
