import Moneta
import SwiftUI

struct EventForm: Equatable {
    enum Repeat: Hashable {
        case never, preset(RepeatPreset), every(Every), custom

        func text(start: Date, in zone: TimeZone = .current) -> String {
            let style = Date.FormatStyle(timeZone: zone)
            return switch self {
            case .never: "Does not repeat"
            case .every(let every): every.text
            case .preset(.daily): "Every day"
            case .preset(.weekdays): "Every weekday"
            case .preset(.weekly): "Every \(start.formatted(style.weekday(.wide)))"
            case .preset(.monthly): "Monthly on day \(Calendar.current(in: zone).component(.day, from: start))"
            case .preset(.yearly): "Every \(start.formatted(style.month(.abbreviated).day()))"
            case .custom, .preset: "Custom"
            }
        }

        var every: Every? {
            if case .every(let every) = self { every } else { nil }
        }

        var short: String? {
            switch self {
            case .never: nil
            case .every(let every): every.short
            case .preset(.daily): "Daily"
            case .preset(.weekdays): "Weekdays"
            case .preset(.weekly): "Weekly"
            case .preset(.monthly): "Monthly"
            case .preset(.yearly): "Yearly"
            case .custom, .preset: "Custom"
            }
        }

        var followsDate: Bool {
            if case .preset = self { true } else { false }
        }

        func rule(start: Date, in zone: TimeZone = .current) -> String? {
            switch self {
            case .never, .custom: nil
            case .preset(let preset): preset.rule(starting: start, in: zone)
            case .every(let every): every.rule
            }
        }
    }

    struct Every: Hashable {
        enum Unit: String, CaseIterable { case day = "DAILY", week = "WEEKLY", month = "MONTHLY", year = "YEARLY" }

        static let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

        var count = 1
        var unit = Unit.week
        var days: Set<Int> = []

        init(count: Int = 1, unit: Unit = .week, days: Set<Int> = []) {
            self.count = count
            self.unit = unit
            self.days = days
        }

        init?(rule: String) {
            var fields: [String: String] = [:]
            for part in rule.dropFirst("RRULE:".count).split(separator: ";") {
                let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            if fields["WKST"] == "MO" || fields["INTERVAL", default: "1"] == "1" { fields["WKST"] = nil }
            guard let unit = fields["FREQ"].flatMap(Unit.init), Set(fields.keys).isSubset(of: ["FREQ", "INTERVAL", "BYDAY"]) else { return nil }
            let days = fields["BYDAY"].map { $0.split(separator: ",").map { Self.codes.firstIndex(of: String($0)) } }
            if let days, unit != .week || days.contains(nil) { return nil }
            self.init(count: fields["INTERVAL"].flatMap(Int.init) ?? 1, unit: unit, days: Set(days?.compactMap { $0 } ?? []))
        }

        var rule: String {
            "RRULE:FREQ=\(unit.rawValue)" + (count > 1 ? ";INTERVAL=\(count)" : "")
                + (unit == .week && !days.isEmpty ? ";BYDAY=" + days.sorted().map { Self.codes[$0] }.joined(separator: ",") : "")
        }

        func name(_ unit: Unit) -> String {
            let word = switch unit { case .day: "day"; case .week: "week"; case .month: "month"; case .year: "year" }
            return count == 1 ? word : word + "s"
        }

        var short: String {
            let picked = days.sorted().map { Calendar.current.shortWeekdaySymbols[$0] }
            if count > 1 { return "Every \(count) \(name(unit))" }
            if unit == .week, picked.count > 1 { return picked.count > 3 ? "\(picked.count) days a week" : picked.joined(separator: ", ") }
            return switch unit { case .day: "Daily"; case .week: "Weekly"; case .month: "Monthly"; case .year: "Yearly" }
        }

        var hidesDays: Bool { unit == .week && days.count > (count > 1 ? 0 : 3) }

        var text: String {
            let every = count == 1 ? "Every \(name(unit))" : "Every \(count) \(name(unit))"
            guard unit == .week, !days.isEmpty else { return every }
            return every + " on " + days.sorted().map { Calendar.current.shortWeekdaySymbols[$0] }.joined(separator: ", ")
        }
    }

    struct Guest: Hashable {
        let email: String
        var name: String

        init(email: String, name: String) {
            self.email = email.lowercased()
            self.name = name
        }

        static func isEmail(_ text: String) -> Bool { text.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s]+/) != nil }

        var initials: String {
            guard !name.contains("@") else { return email.first.map { String($0).uppercased() } ?? "" }
            return name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        }
    }

    struct Place {
        let name: String
        let detail: String?

        init(_ location: String) {
            let parts = location.split(separator: ", ", maxSplits: 1).map(String.init)
            name = parts.first ?? location
            detail = parts.count > 1 ? parts[1] : nil
        }
    }

    static let presets: [RepeatPreset] = [.daily, .weekdays, .weekly, .monthly, .yearly]
    static let quickReminders = [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]
    static let mostReminders = 5
    static let colors: [(id: String, name: String, hex: UInt32)] = [
        ("3", "Grape", 0x6F63D9), ("9", "Blueberry", 0x5496EE), ("10", "Basil", 0x42B780),
        ("5", "Banana", 0xE8AA25), ("6", "Tangerine", 0xE07A2F), ("4", "Flamingo", 0xD9468A),
    ]

    var title: String
    var repeats: Repeat
    var ends: RepeatEnd
    let zone: TimeZone
    var calendar: String
    var location: String
    var notes: String
    var guests: [Guest]
    var meet: Bool
    var reminders: [Int]
    var savedReminders: [Reminder]
    var busy: Bool
    var visibility: Event.Visibility
    var color: String?

    init(_ event: Event, rules: [String], start: Date, defaults: [Reminder]) {
        title = event.summary ?? ""
        zone = event.start.zone ?? .current
        ends = RepeatEnd(rules: rules, in: zone)
        repeats = Self.repeating(Self.repeatLines(rules).map(RepeatEnd.removed), start: start, in: zone)
        calendar = event.calendar ?? ""
        location = event.location ?? ""
        notes = event.description.map(Self.plain) ?? ""
        guests = (event.attendees ?? []).map { Guest(email: $0.email, name: $0.displayName ?? $0.email) }
        meet = event.videoLink != nil
        savedReminders = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : defaults
        reminders = Self.minutes(savedReminders)
        busy = event.transparency != .free
        visibility = event.visibility ?? .default
        color = event.colorId
    }

    func zone(of times: EventStore.Sketch) -> TimeZone { times.allDay ? .current : zone }

    func edit(from initial: EventForm, rules: [String], times: EventStore.Sketch, initialTimes: EventStore.Sketch, new: Bool) -> EventEdit {
        var edit = EventEdit()
        if new || title != initial.title { edit.title = title.trimmingCharacters(in: .whitespaces) }
        if location != initial.location { edit.location = location }
        if notes != initial.notes { edit.description = notes }
        edit.setTimes(
            start: times.start, end: times.end, allDay: times.allDay,
            from: new ? nil : (initialTimes.start, initialTimes.end, initialTimes.allDay), zone: .current)
        if new { edit.startZone = .current }
        let current = Self.repeatLines(rules).map(RepeatEnd.removed)
        let lines = switch repeats {
        case .custom: current
        default: repeats.rule(start: times.start, in: zone(of: times)).map { [$0] } ?? []
        }
        if repeats != initial.repeats && lines != current { edit.recurrence = lines }
        if repeats != .never, edit.recurrence != nil || ends != initial.ends { edit.ends = ends }
        if new || calendar != initial.calendar { edit.calendar = calendar }
        let before = Set(initial.guests.map(\.email)), after = Set(guests.map(\.email))
        edit.invite(guests.map(\.email).filter { !before.contains($0) })
        edit.removeGuests = initial.guests.map(\.email).filter { !after.contains($0) }
        if meet != initial.meet { edit.meet = meet }
        if reminders != Self.minutes(savedReminders) {
            edit.reminders = Event.Reminders(useDefault: false, overrides: reminders.flatMap { minutes in
                let saved = savedReminders.filter { $0.minutes == minutes }
                return saved.isEmpty ? [Reminder(argument: "popup:\(minutes)")!] : saved
            })
        }
        if new || busy != initial.busy { edit.availability = busy ? .busy : .free }
        if new || visibility != initial.visibility { edit.visibility = visibility }
        if color != initial.color { edit.colorId = color ?? "" }
        return edit
    }

    func repeatDetail(_ times: EventStore.Sketch, owned: Bool) -> String? {
        guard let short = repeats.short else { return nil }
        let full = !owned || repeats.every?.hidesDays == true
        let text = full ? repeats.text(start: times.start, in: zone(of: times)) : short
        switch ends {
        case .never: return full ? text : nil
        case .on: return "\(text) until \(ends.name)"
        case .after: return "\(text), \(ends.name)"
        }
    }

    mutating func follow(from old: DateComponents, to new: DateComponents, initial: EventForm) {
        if repeats != initial.repeats, case .every(var every) = repeats, every.unit == .week, every.days == [old.weekday! - 1] {
            every.days = [new.weekday! - 1]
            repeats = .every(every)
        }
        if ends != initial.ends, let last = ends.lastDay(in: .current), let first = Calendar.current.date(from: new), last < first {
            ends = .day(of: first, in: .current)
        }
    }

    private static func repeatLines(_ rules: [String]) -> [String] { rules.filter { $0.hasPrefix("RRULE:") } }

    static func repeating(_ lines: [String], start: Date, in zone: TimeZone = .current) -> Repeat {
        if lines.isEmpty { return .never }
        guard lines.count == 1 else { return .custom }
        let every = Every(rule: lines[0])
        let rule = every?.rule ?? lines[0]
        if let preset = presets.first(where: { $0.rule(starting: start, in: zone) == rule }) { return .preset(preset) }
        return every.map(Repeat.every) ?? .custom
    }

    static func color(_ id: String?) -> (id: String, name: String, hex: UInt32)? { colors.first { $0.id == id } }

    static func hex(_ id: String?) -> String? { color(id).map { String(format: "#%06X", $0.hex) } }

    static func minutes(_ reminders: [Reminder]) -> [Int] { Set(reminders.map(\.minutes)).sorted() }

    mutating func toggleReminder(_ minutes: Int) {
        if let index = reminders.firstIndex(of: minutes) {
            reminders.remove(at: index)
        } else if reminders.count < Self.mostReminders {
            reminders = (reminders + [minutes]).sorted()
        }
    }

    var alertText: String {
        reminders.map(Self.reminderName).joined(separator: ", ") + (reminders.contains { $0 > 0 } ? " before" : "")
    }

    static func reminderName(_ minutes: Int) -> String {
        guard minutes > 0 else { return "When it starts" }
        let (size, unit) = [(10080, "week"), (1440, "day"), (60, "hour")].first { minutes % $0.0 == 0 } ?? (1, "min")
        let count = minutes / size
        return "\(count) \(unit)\(count > 1 && unit != "min" ? "s" : "")"
    }

    static func reminderText(_ minutes: Int) -> String {
        reminderName(minutes) + (minutes > 0 ? " before" : "")
    }

    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour!
        return String(format: "%d:%02d %@", (hour + 11) % 12 + 1, parts.minute!, hour < 12 ? "am" : "pm")
    }

    static func length(_ start: Date, _ end: Date) -> String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private static func plain(_ html: String) -> String {
        html.replacing(/<br\s*\/?>|<\/p>|<\/li>/.ignoresCase(), with: "\n")
            .replacing(/<[^>]+>/, with: "")
            .replacing("&nbsp;", with: " ").replacing("&lt;", with: "<").replacing("&gt;", with: ">")
            .replacing("&quot;", with: "\"").replacing("&#39;", with: "'").replacing("&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension RepeatEnd {
    var name: String {
        switch self {
        case .never: "Never"
        case .on:
            lastDay(in: .current).map { day in
                let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
                return day.formatted(Calendar.current.isDate(day, equalTo: .now, toGranularity: .year) ? style : style.year())
            } ?? ""
        case .after(let count): count == 1 ? "1 time" : "\(count) times"
        }
    }
}
