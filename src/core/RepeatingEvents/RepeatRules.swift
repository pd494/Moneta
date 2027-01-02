import Foundation

public let weekdayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
private let supportedKeys: Set = ["FREQ", "INTERVAL", "COUNT", "UNTIL", "WKST", "BYDAY", "BYMONTHDAY"]
private let utc = Calendar.gregorian(.gmt)

public enum RepeatPreset: String, Sendable {
    case daily, weekdays, weekly, monthly, yearly
    case monthlyWeekday = "monthly-weekday"
    case monthlyLastWeekday = "monthly-last-weekday"

    public func rule(starting start: Date, in zone: TimeZone) -> String {
        let calendar = Calendar.gregorian(zone)
        let day = calendar.component(.day, from: start)
        let weekday = weekdayCodes[calendar.component(.weekday, from: start) - 1]
        return switch self {
        case .daily: "RRULE:FREQ=DAILY"
        case .weekdays: "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
        case .weekly: "RRULE:FREQ=WEEKLY;BYDAY=" + weekday
        case .monthly: "RRULE:FREQ=MONTHLY;BYMONTHDAY=\(day)"
        case .monthlyWeekday: "RRULE:FREQ=MONTHLY;BYDAY=\((day - 1) / 7 == 4 ? -1 : (day - 1) / 7 + 1)\(weekday)"
        case .monthlyLastWeekday: "RRULE:FREQ=MONTHLY;BYDAY=-1" + weekday
        case .yearly: "RRULE:FREQ=YEARLY"
        }
    }
}

struct Placement {
    let start: Date
    let zone: TimeZone
    let allDay: Bool

    func wall(_ date: Date) -> Date {
        let floating = date + TimeInterval(zone.secondsFromGMT(for: date))
        return allDay ? utc.startOfDay(for: floating) : floating
    }

    func slotWall(_ slot: Date) -> Date {
        let shown = wall(slot)
        let nominal = utc.startOfDay(for: shown) + wall(start).timeIntervalSince(utc.startOfDay(for: wall(start)))
        return instant(nominal) == slot ? nominal : shown
    }

    func instant(_ wall: Date) -> Date {
        let offset = zone.secondsFromGMT(for: wall)
        if zone.secondsFromGMT(for: wall - 86_400) == offset, zone.secondsFromGMT(for: wall + 86_400) == offset {
            return wall - TimeInterval(offset)
        }
        return Calendar.gregorian(zone).date(from: utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: wall))!
    }

    func compact(_ date: Date) -> String {
        if allDay { return date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day().dateSeparator(.omitted)) }
        return date.formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
    }
}

struct RepeatRules {
    let lines: [String]
    let placement: Placement

    func edited(to new: Placement, _ edit: EventEdit) throws -> (lines: [String], start: Date) {
        let old = placement
        if edit.recurrence?.isEmpty == true { return ([], new.start) }

        let rules = edit.recurrence ?? lines.filter { $0.hasPrefix("RRULE:") }
        if rules.isEmpty {
            guard !edit.repeats, lines.contains(where: { $0.hasPrefix("RDATE") }) else {
                throw HTTPError(400, "the event does not repeat", reason: "invalid")
            }
            let delta = new.wall(new.start).timeIntervalSince(old.wall(old.start))
            return (["RDATE", "EXDATE"].flatMap { key in
                let dates = Self.dateLines(key, in: lines, zone: old.zone) + (key == "EXDATE" ? edit.excluding : [])
                return formatDates(key, dates.map { new.instant(old.wall($0) + delta) }, in: new)
            }, new.start)
        }
        let results = try rules.map { try editRule($0, to: new, edit) }
        let other = lines.filter { !$0.hasPrefix("RRULE:") && !$0.hasPrefix("EXDATE") }
        let output = results.map(\.rule) + other + formatDates("EXDATE", results[0].excluded, in: new)
        return (output, results.map(\.start).min()!)
    }

    private func editRule(_ line: String, to new: Placement, _ edit: EventEdit) throws -> (rule: String, start: Date, excluded: [Date]) {
        let old = placement
        var edit = edit
        var rule = parts(of: line)
        guard ["DAILY", "WEEKLY", "MONTHLY", "YEARLY"].contains(entries("FREQ", in: rule).first ?? "") else {
            throw HTTPError(400, "invalid recurrence frequency")
        }

        switch edit.ends {
        case .after(let count): edit.count = count
        case .on(let day):
            let calendar = Calendar.gregorian(new.zone)
            edit.until = calendar.adding(days: 1, to: calendar.startOfDay(for: max(calendar.date(from: day)!, new.start)))
        case .never: rule = parts(of: RepeatEnd.removed(from: line))
        case nil: break
        }

        let oldWall = old.wall(old.start)
        let newWall = new.wall(new.start)
        let days = utc.days(from: oldWall, to: newWall)
        let anchor = new.wall(edit.anchor ?? new.start)
        if edit.recurrence == nil {
            if days != 0 {
                guard rule.allSatisfy({ supportedKeys.contains(String($0.prefix { $0 != "=" })) }) else {
                    throw HTTPError(400, "cannot move a series with the repeat rule " + rule.joined(separator: ";"), reason: "invalid")
                }
                rule = try rebased(rule, days: days, from: utc.adding(days: -days, to: anchor))
            }
            if old.allDay != new.allDay, edit.until == nil, let until = ruleEnd(rule, in: old.zone) {
                guard let last = old.allDay ? until : slots(of: line, through: until).last else {
                    throw HTTPError(400, "the repeat rule has no matching dates", reason: "invalid")
                }
                edit.until = new.instant(utc.adding(days: 1, to: utc.startOfDay(for: old.wall(last))))
            }
        }
        rule = restricted(rule, edit, in: new)
        guard ["COUNT", "INTERVAL"].allSatisfy({ key in
            entries(key, in: rule).allSatisfy { (Int32($0) ?? 0) > 0 }
        }), entries("COUNT", in: rule).isEmpty || entries("UNTIL", in: rule).isEmpty else {
            throw HTTPError(400, "invalid recurrence bounds")
        }

        let freq = entries("FREQ", in: rule).first
        let wkst = wkstIndex(in: rule)
        let source = parts(of: line)
        let drag = periodOf(utc.adding(days: -days, to: anchor), freq: freq, wkst: wkst)
        let offset = periodOffset(from: drag, to: periodOf(anchor, freq: freq, wkst: wkst), freq: freq)
        func moved(_ wall: Date) -> Date {
            let shifted = newWall + wall.timeIntervalSince(oldWall)
            guard days != 0, edit.recurrence == nil, edit.days == nil else { return shifted }
            let destination = periodOf(utc.startOfDay(for: shifted), freq: freq, wkst: wkst)
            if periodDays(rule, period: destination, anchor: anchor).contains(utc.startOfDay(for: shifted)) { return shifted }
            let original = periodOf(wall, freq: freq, wkst: wkst)
            let originalDays = periodDays(source, period: original, anchor: oldWall)
            guard let index = originalDays.firstIndex(of: utc.startOfDay(for: wall)) else { return shifted }
            let target = stepPeriod(original, by: offset, freq: freq)
            let dates = periodDays(rule, period: target, anchor: anchor)
            guard dates.indices.contains(index) else { return shifted }
            return dates[index] + shifted.timeIntervalSince(utc.startOfDay(for: shifted))
        }
        let first = moved(oldWall)
        let matchAnchor = edit.recurrence == nil ? anchor : first
        var startWall = first
        if !lines.isEmpty && (edit.recurrence != nil || edit.days != nil || days != 0) {
            guard let hit = firstMatch(rule, from: first, anchor: matchAnchor) else {
                throw HTTPError(400, "the repeat rule has no matching dates", reason: "invalid")
            }
            startWall = hit
        }
        let start = startWall == newWall ? new.start : new.instant(startWall)

        if let until = ruleEnd(rule, in: new.zone) {
            if start > until, edit.recurrence != nil || edit.days != nil {
                throw HTTPError(400, "the repeat rule ends before its first match", reason: "invalid")
            }
            if !edit.repeats, start != old.start || old.zone != new.zone, let limit = ruleEnd(source, in: old.zone),
                let last = slots(of: line, through: limit).last {
                let final = new.instant(moved(old.slotWall(last)))
                let revised = RepeatRules(lines: [], placement: new)
                let current = "RRULE:" + rule.joined(separator: ";")
                if final > until || !revised.slots(of: current, from: final + 1, through: until).isEmpty {
                    edit.until = new.allDay ? Calendar.gregorian(new.zone).adding(days: 1, to: final) : final + 1
                    rule = restricted(rule, edit, in: new)
                }
            }
        }
        let included = Set(Self.dateLines("RDATE", in: lines, zone: old.zone))
        let excluded = Self.dateLines("EXDATE", in: lines, zone: old.zone) + edit.excluding
        let movedExclusions = excluded.map { date in
            if included.contains(date), old.allDay == new.allDay { return date }
            return new.instant(moved(old.slotWall(date)))
        }
        return ("RRULE:" + rule.joined(separator: ";"), start, movedExclusions)
    }

    private func ruleEnd(_ rule: [String], in zone: TimeZone) -> Date? {
        guard let value = entries("UNTIL", in: rule).first else { return nil }
        return Self.dateLines("UNTIL", in: ["UNTIL:" + value], zone: zone).first
    }

    func slots(of line: String, from first: Date = .distantPast, through last: Date) -> [Date] {
        let parts = parts(of: line)
        let freq = entries("FREQ", in: parts).first
        let interval = entries("INTERVAL", in: parts).first.flatMap(Int.init) ?? 1
        let count = entries("COUNT", in: parts).first.flatMap(Int.init)
        let end = min(last, ruleEnd(parts, in: placement.zone) ?? last)
        guard interval > 0, end >= placement.start else { return [] }
        let wall = placement.wall(placement.start)
        let anchor = utc.startOfDay(for: wall)
        let wkst = wkstIndex(in: parts)
        let base = periodOf(anchor, freq: freq, wkst: wkst)
        let final = periodOf(utc.startOfDay(for: placement.wall(end)), freq: freq, wkst: wkst)
        let distance = periodOffset(from: base, to: final, freq: freq)
        let target = periodOf(utc.adding(days: -1, to: utc.startOfDay(for: placement.wall(max(first, placement.start)))), freq: freq, wkst: wkst)
        let skipped = count == nil ? (max(0, periodOffset(from: base, to: target, freq: freq)) + interval - 1) / interval * interval : 0
        let clock = wall.timeIntervalSince(anchor)
        let hours = placement.allDay ? [] : entries("BYHOUR", in: parts).compactMap(Int.init).sorted()
        let minutes = placement.allDay ? [] : entries("BYMINUTE", in: parts).compactMap(Int.init).sorted()
        let times = (hours.isEmpty ? [Int(clock) / 3_600] : hours).flatMap { hour in
            (minutes.isEmpty ? [Int(clock) / 60 % 60] : minutes).map { TimeInterval(hour * 3_600 + $0 * 60) + clock.truncatingRemainder(dividingBy: 60) }
        }
        let cycle = TimeInterval(146_097 * interval) * 86_400
        var quiet = anchor + cycle
        var slots: [Date] = []
        var taken = 0
        var previous = Date.distantPast
        for offset in stride(from: skipped, through: distance, by: interval) {
            let period = stepPeriod(base, by: offset, freq: freq)
            if count != nil, period > quiet { return slots }
            for day in periodDays(parts, period: period, anchor: anchor) where day >= anchor {
                for time in times where day + time >= wall {
                    let slot = day + time == wall ? placement.start : placement.instant(day + time)
                    if slot > end || taken == count { return slots }
                    guard slot > previous else { continue }
                    previous = slot
                    taken += 1
                    quiet = day + cycle
                    if slot >= first { slots.append(slot) }
                }
            }
        }
        return slots
    }

    func occurrences(from first: Date = .distantPast, through last: Date) -> Set<Date> {
        var slots = Set(([placement.start] + Self.dateLines("RDATE", in: lines, zone: placement.zone)).filter { $0 >= first })
        for line in lines where line.hasPrefix("RRULE:") {
            slots.formUnion(self.slots(of: line, from: first, through: last))
        }
        for line in lines where line.hasPrefix("EXRULE:") {
            slots.subtract(self.slots(of: line, from: first, through: last))
        }
        return slots
    }

    var first: Date {
        (Self.dateLines("RDATE", in: lines, zone: placement.zone) + [placement.start]).min()!
    }

    var end: Date {
        let rules = lines.filter { $0.hasPrefix("RRULE:") }.map { ruleEnd(parts(of: $0), in: placement.zone) ?? .distantFuture }
        return (rules + Self.dateLines("RDATE", in: lines, zone: placement.zone) + [placement.start]).max()!
    }

    func countedAsUntil() -> RepeatRules {
        RepeatRules(lines: lines.map { line in
            let rule = parts(of: line)
            guard line.hasPrefix("RRULE:"), !entries("COUNT", in: rule).isEmpty else { return line }
            let last = slots(of: line, through: placement.instant(yearStart(10_000))).last ?? placement.start
            var edit = EventEdit()
            edit.until = placement.allDay ? Calendar.gregorian(placement.zone).adding(days: 1, to: last) : last + 1
            return "RRULE:" + restricted(rule, edit, in: placement).joined(separator: ";")
        }, placement: placement)
    }

    static func shifted(_ base: Date, from old: Date, in oldZone: TimeZone, to new: Date, in newZone: TimeZone) -> Date {
        let from = Placement(start: base, zone: oldZone, allDay: false)
        let target = Placement(start: new, zone: newZone, allDay: false)
        return target.instant(target.wall(new) - from.slotWall(old).timeIntervalSince(from.wall(base)))
    }

    static func dateLines(_ prefix: String, in lines: [String], zone: TimeZone) -> [Date] {
        var dates: [Date] = []
        for line in lines where line.hasPrefix(prefix) {
            let sides = line.split(separator: ":", maxSplits: 1)
            guard sides.count == 2 else { continue }
            let lineZone = sides[0].split(separator: ";").first { $0.hasPrefix("TZID=") }
                .flatMap { TimeZone(identifier: String($0.dropFirst(5))) } ?? zone
            for raw in sides[1].split(separator: ",") {
                guard let value = raw.split(separator: "/", maxSplits: 1).first else { continue }
                let digits = value.filter(\.isNumber)
                guard let number = Int(digits), digits.count == (value.contains("T") ? 14 : 8) else { continue }
                let parts = value.contains("T") ? components(number / 1_000_000, number % 1_000_000) : components(number)
                if let date = Calendar.gregorian(value.hasSuffix("Z") ? .gmt : lineZone).date(from: parts) {
                    dates.append(date)
                }
            }
        }
        return dates
    }

    func skipping(_ dates: Set<Date>) -> [String] { lines + formatDates("EXDATE", Array(dates), in: placement) }

    private func formatDates(_ prefix: String, _ dates: [Date], in placement: Placement) -> [String] {
        let sorted = Set(dates).sorted()
        guard !sorted.isEmpty else { return [] }
        return [(placement.allDay ? "\(prefix);VALUE=DATE:" : "\(prefix):") + sorted.map(placement.compact).joined(separator: ",")]
    }

    private func parts(of line: String) -> [String] {
        line.split(separator: ":", maxSplits: 1).last?.split(separator: ";").map(String.init) ?? []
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
            added.append("UNTIL=" + new.compact(last))
        }
        if let every = edit.every, every > 1 { added.append("INTERVAL=\(every)") }
        parts.insert(contentsOf: added, at: 1)
        if let days = edit.days {
            parts.removeAll { $0.hasPrefix("BYDAY=") }
            parts.append("BYDAY=" + days.joined(separator: ","))
        }
        return parts
    }

    private func rebased(_ parts: [String], days: Int, from anchor: Date) throws -> [String] {
        let frequency = entries("FREQ", in: parts).first
        func rebasedSelector(_ key: String, _ entry: String) throws -> String {
            if key == "BYDAY", let index = weekdayCodes.firstIndex(of: entry) {
                return weekdayCodes[((index + days) % 7 + 7) % 7]
            }
            let yearly = frequency == "YEARLY" && key == "BYDAY"
            let period = yearly ? yearStart(utc.component(.year, from: anchor)) : monthStart(anchor)
            let selector = [yearly ? "FREQ=YEARLY" : "FREQ=MONTHLY", key + "=" + entry]
            guard let date = firstMatch(selector, from: period, anchor: anchor) else {
                throw HTTPError(400, "the repeat rule has no matching dates", reason: "invalid")
            }
            let moved = utc.adding(days: days, to: date)
            let unit: Calendar.Component = yearly ? .year : .month
            let position = utc.ordinality(of: .day, in: unit, for: moved)!
            let length = utc.range(of: .day, in: unit, for: moved)!.count
            let offset = entry.hasPrefix("-") ? position - length - 1 : position
            if key == "BYMONTHDAY" { return String(offset) }
            let ordinal = offset.signum() * ((abs(offset) - 1) / 7 + 1)
            return String(ordinal) + weekdayCodes[utc.component(.weekday, from: moved) - 1]
        }
        return try parts.map { part in
            guard let key = ["BYDAY", "BYMONTHDAY"].first(where: { part.hasPrefix($0 + "=") }) else { return part }
            let selectors = try entries(key, in: [part]).map { try rebasedSelector(key, $0) }
            return key + "=" + selectors.joined(separator: ",")
        }
    }

    private static func components(_ day: Int, _ time: Int = 0) -> DateComponents {
        DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100, hour: time / 10000, minute: time / 100 % 100, second: time % 100)
    }

    private func monthStart(_ day: Date) -> Date {
        utc.date(from: utc.dateComponents([.year, .month], from: day))!
    }

    private func wkstIndex(in parts: [String]) -> Int {
        entries("WKST", in: parts).first.flatMap { weekdayCodes.firstIndex(of: $0) } ?? 1
    }

    private func weekStart(of day: Date, wkst: Int) -> Date {
        let offset = (utc.component(.weekday, from: day) - 1 - wkst + 7) % 7
        return utc.adding(days: -offset, to: utc.startOfDay(for: day))
    }

    private func yearStart(_ year: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: 1, day: 1))!
    }

    private func week1Start(of year: Int, wkst: Int) -> Date {
        let jan1 = yearStart(year)
        let offset = (utc.component(.weekday, from: jan1) - 1 - wkst + 7) % 7
        return utc.adding(days: offset <= 3 ? -offset : 7 - offset, to: jan1)
    }

    private func periodOf(_ day: Date, freq: String?, wkst: Int) -> Date {
        switch freq {
        case "DAILY": day
        case "WEEKLY": weekStart(of: day, wkst: wkst)
        case "MONTHLY": monthStart(day)
        default: yearStart(utc.component(.year, from: day))
        }
    }

    private func stepPeriod(_ period: Date, by n: Int, freq: String?) -> Date {
        switch freq {
        case "DAILY": period + TimeInterval(n) * 86_400
        case "WEEKLY": period + TimeInterval(n) * 604_800
        case "MONTHLY": utc.date(byAdding: .month, value: n, to: period)!
        default: yearStart(utc.component(.year, from: period) + n)
        }
    }

    private func periodOffset(from a: Date, to b: Date, freq: String?) -> Int {
        switch freq {
        case "DAILY": Int(b.timeIntervalSince(a) / 86_400)
        case "WEEKLY": Int(b.timeIntervalSince(a) / 604_800)
        case "MONTHLY":
            utc.component(.year, from: b) * 12 + utc.component(.month, from: b) - utc.component(.year, from: a) * 12 - utc.component(.month, from: a)
        default: utc.component(.year, from: b) - utc.component(.year, from: a)
        }
    }

    private func daysInMonth(_ start: Date) -> [Date] {
        (0..<utc.range(of: .day, in: .month, for: start)!.count).map { start + TimeInterval($0) * 86_400 }
    }

    private func matchesDay(_ day: Date, in values: [Int], of unit: Calendar.Component) -> Bool {
        let position = utc.ordinality(of: .day, in: unit, for: day)!
        let length = utc.range(of: .day, in: unit, for: day)!.count
        return values.contains { $0 > 0 ? $0 == position : $0 < 0 && length + $0 + 1 == position }
    }

    private func matchesWeekday(_ day: Date, in entries: [String], yearly: Bool, ignoreOrdinal: Bool) -> Bool {
        let wd = weekdayCodes[utc.component(.weekday, from: day) - 1]
        return entries.contains { entry in
            guard entry.suffix(2) == wd else { return false }
            guard !ignoreOrdinal, let n = Int(entry.dropLast(2)) else { return true }
            let (pos, length) = yearly
                ? (utc.ordinality(of: .day, in: .year, for: day)!, utc.range(of: .day, in: .year, for: day)!.count)
                : (utc.component(.day, from: day), utc.range(of: .day, in: .month, for: day)!.count)
            return n > 0 ? (pos - 1) / 7 + 1 == n : (length - pos) / 7 + 1 == -n
        }
    }

    private func periodDays(_ parts: [String], period: Date, anchor: Date) -> [Date] {
        let freq = entries("FREQ", in: parts).first
        let months = entries("BYMONTH", in: parts).compactMap(Int.init)
        let weekNos = entries("BYWEEKNO", in: parts).compactMap(Int.init)
        let yearDays = entries("BYYEARDAY", in: parts).compactMap(Int.init)
        let monthDays = entries("BYMONTHDAY", in: parts).compactMap(Int.init)
        let weekdays = entries("BYDAY", in: parts)
        let positions = entries("BYSETPOS", in: parts).compactMap(Int.init)
        let wkst = wkstIndex(in: parts)
        let anchorMonth = utc.component(.month, from: anchor)
        let anchorDay = utc.component(.day, from: anchor)
        let anchorWeekday = weekdayCodes[utc.component(.weekday, from: anchor) - 1]

        var days: [Date]
        switch freq {
        case "DAILY":
            days = [period]
        case "WEEKLY":
            days = (0..<7).map { period + TimeInterval($0) * 86_400 }
            if weekdays.isEmpty { days = days.filter { matchesWeekday($0, in: [anchorWeekday], yearly: false, ignoreOrdinal: true) } }
        case "MONTHLY":
            if !months.isEmpty, !months.contains(utc.component(.month, from: period)) { return [] }
            days = daysInMonth(period)
            if monthDays.isEmpty && weekdays.isEmpty { days = days.filter { utc.component(.day, from: $0) == anchorDay } }
        default:
            let year = utc.component(.year, from: period)
            if !weekNos.isEmpty {
                let w1 = week1Start(of: year, wkst: wkst)
                let numWeeks = utc.days(from: w1, to: week1Start(of: year + 1, wkst: wkst)) / 7
                var set: Set<Date> = []
                for w in weekNos where w != 0 {
                    let idx = w > 0 ? w - 1 : numWeeks + w
                    for d in 0..<7 {
                        let day = utc.adding(days: idx * 7 + d, to: w1)
                        if utc.component(.year, from: day) == year { set.insert(day) }
                    }
                }
                days = set.sorted()
            } else if !yearDays.isEmpty {
                let length = utc.range(of: .day, in: .year, for: period)!.count
                days = Set(yearDays.compactMap { v -> Date? in
                    let doy = v > 0 ? v : (v < 0 ? length + v + 1 : 0)
                    return 1...length ~= doy ? utc.adding(days: doy - 1, to: period) : nil
                }).sorted()
            } else if months.isEmpty && !(monthDays.isEmpty && weekdays.isEmpty) {
                days = (0..<utc.range(of: .day, in: .year, for: period)!.count).map { utc.adding(days: $0, to: period) }
            } else {
                let targetMonths = months.isEmpty ? [anchorMonth] : Set(months).sorted().filter { 1...12 ~= $0 }
                days = targetMonths.flatMap { daysInMonth(utc.date(from: DateComponents(year: year, month: $0, day: 1))!) }
                if monthDays.isEmpty && weekdays.isEmpty { days = days.filter { utc.component(.day, from: $0) == anchorDay } }
            }
        }

        if !months.isEmpty && freq != "MONTHLY" { days = days.filter { months.contains(utc.component(.month, from: $0)) } }
        if !yearDays.isEmpty && !(freq == "YEARLY" && weekNos.isEmpty) { days = days.filter { matchesDay($0, in: yearDays, of: .year) } }
        if !monthDays.isEmpty { days = days.filter { matchesDay($0, in: monthDays, of: .month) } }
        if !weekdays.isEmpty {
            let ignoreOrdinal = freq == "DAILY" || freq == "WEEKLY" || !weekNos.isEmpty
            let yearly = freq == "YEARLY" && weekNos.isEmpty && months.isEmpty && (monthDays.isEmpty || !yearDays.isEmpty)
            days = days.filter { matchesWeekday($0, in: weekdays, yearly: yearly, ignoreOrdinal: ignoreOrdinal) }
        }
        if !positions.isEmpty {
            var selected: Set<Date> = []
            for pos in positions where pos != 0 {
                let idx = pos > 0 ? pos - 1 : days.count + pos
                if days.indices.contains(idx) { selected.insert(days[idx]) }
            }
            days = selected.sorted()
        }
        return days
    }

    private func firstMatch(_ parts: [String], from first: Date, anchor: Date) -> Date? {
        let firstDay = utc.startOfDay(for: first)
        let freq = entries("FREQ", in: parts).first
        let interval = max(1, entries("INTERVAL", in: parts).first.flatMap(Int.init) ?? 1)
        let base = periodOf(firstDay, freq: freq, wkst: wkstIndex(in: parts))
        let cycle = periodOffset(from: base, to: utc.date(byAdding: .year, value: 400, to: base)!, freq: freq)
        var (a, b) = (cycle, interval)
        while b != 0 { (a, b) = (b, a % b) }
        let limit = cycle / a
        let anchorDay = utc.startOfDay(for: anchor)
        let endOfFourDigitYears = yearStart(10_000)
        let last = periodOffset(from: base, to: endOfFourDigitYears, freq: freq)
        for i in 0...limit {
            guard i <= last / interval else { return nil }
            if let hit = periodDays(parts, period: stepPeriod(base, by: i * interval, freq: freq), anchor: anchorDay).first(where: { $0 >= firstDay }) {
                return hit < endOfFourDigitYears ? hit + first.timeIntervalSince(firstDay) : nil
            }
        }
        return nil
    }

    func split(at split: Date, cancelled: [Date], moving: Bool) throws -> SplitRules {
        if split == placement.start {
            return SplitRules(earlier: nil, following: lines, start: split, skippedCount: 0)
        }

        let zone = placement.zone
        let included = Self.dateLines("RDATE", in: lines, zone: zone)
        let excluded = Self.dateLines("EXDATE", in: lines, zone: zone)
        var occurrences: Set<Date> = []
        var rules: [(line: String, dates: [Date])] = []
        for line in lines where line.hasPrefix("RRULE:") {
            let dates = slots(of: line, through: split)
            occurrences.formUnion(dates)
            rules.append((line, dates))
        }
        let extraDate = !occurrences.contains(split)
        guard !extraDate || included.contains(split) else {
            throw HTTPError(410, "the occurrence no longer belongs to the series")
        }

        let local = Calendar.gregorian(zone)
        let clock: Set<Calendar.Component> = [.hour, .minute, .second]
        let usualTime = local.dateComponents(clock, from: placement.start)
        let shiftedClock = local.dateComponents(clock, from: split) != usualTime
        var start = split
        if extraDate || (shiftedClock && !moving) {
            let earlier = occurrences.filter { $0 < split && local.dateComponents(clock, from: $0) == usualTime }
            start = earlier.max() ?? placement.start
        }

        var earlier: [String] = []
        var following: [String] = []
        for (line, dates) in rules {
            let rule = parts(of: line)
            let count = entries("COUNT", in: rule).first.flatMap(Int.init)
            let used = dates.prefix { $0 < split }.count
            let ended = ruleEnd(rule, in: zone).map { $0 < split } == true
            if count == used || ended {
                earlier.append(line)
                continue
            }
            var ending = EventEdit()
            if used > 0 { ending.count = used } else { ending.until = local.startOfDay(for: split) }
            let trimmed = restricted(rule, ending, in: placement)
            earlier.append("RRULE:" + trimmed.joined(separator: ";"))

            var restarting = EventEdit()
            if let count {
                let consumed = dates.prefix { $0 < start }.count
                restarting.count = count - consumed
            }
            let remaining = restricted(rule, restarting, in: placement)
            following.append("RRULE:" + remaining.joined(separator: ";"))
        }

        if following.isEmpty { start = split }
        earlier += formatDates("EXDATE", excluded.filter { $0 < split }, in: placement)
        earlier += formatDates("RDATE", included.filter { $0 < split }, in: placement)
        let laterDates = included.filter { $0 > split || ($0 == split && extraDate && start != split) }
        following += formatDates("RDATE", laterDates, in: placement)

        let skipped = occurrences.filter { $0 >= start && $0 < split }
        if !following.isEmpty {
            var omissions = excluded.filter { $0 >= split }
            omissions += cancelled
            omissions += skipped
            if start != split { omissions.append(start) }
            following += formatDates("EXDATE", omissions, in: placement)
        }
        return SplitRules(earlier: earlier, following: following, start: start, skippedCount: skipped.count)
    }
}

struct SplitRules {
    let earlier: [String]?
    let following: [String]
    let start: Date
    let skippedCount: Int
}
