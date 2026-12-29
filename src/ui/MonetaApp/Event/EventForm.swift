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
            case .preset(let preset): preset.weekday(of: start, in: zone).map { "Monthly on the \($0.name)" } ?? "Custom"
            case .custom: "Custom"
            }
        }

        var every: Every? {
            if case .every(let every) = self { every } else { nil }
        }

        func isCustom(ends: RepeatEnd = .never) -> Bool {
            switch self {
            case .never: false
            case .preset: ends != .never
            case .every, .custom: true
            }
        }

        var short: String? {
            switch self {
            case .never: nil
            case .every(let every): every.short
            case .preset(.daily): "Daily"
            case .preset(.weekdays): "Weekdays"
            case .preset(.weekly): "Weekly"
            case .preset(.monthly), .preset(.monthlyWeekday), .preset(.monthlyLastWeekday): "Monthly"
            case .preset(.yearly): "Yearly"
            case .custom: "Custom"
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

        mutating func follow(from old: Date, to new: Date) {
            switch self {
            case .every(var every):
                let weekdays = [old, new].map { Calendar.current.component(.weekday, from: $0) - 1 }
                if every.days == [weekdays[0]] { every.days = [weekdays[1]] }
                if let weekday = every.weekdayOfMonth, WeekdayOfMonth.choices(for: old, in: .current).contains(weekday) {
                    let choices = WeekdayOfMonth.choices(for: new, in: .current)
                    every.weekdayOfMonth = choices.first { $0.isLast == weekday.isLast } ?? choices.first
                }
                self = .every(every)
            case .preset(let preset) where !preset.suits(new, in: .current):
                self = .preset(preset == .monthlyWeekday ? .monthlyLastWeekday : .monthlyWeekday)
            case .never, .preset, .custom: break
            }
        }

        var hidesDays: Bool {
            switch self {
            case .every(let every): every.hidesDays
            case .preset(let preset): RepeatPreset.weekdaysOfMonth.contains(preset)
            case .never, .custom: false
            }
        }
    }

    struct Every: Hashable {
        enum Unit: String, CaseIterable {
            case day = "DAILY", week = "WEEKLY", month = "MONTHLY", year = "YEARLY"

            var name: String {
                switch self { case .day: "day"; case .week: "week"; case .month: "month"; case .year: "year" }
            }
        }

        static let codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

        var count = 1
        var unit = Unit.week
        var days: Set<Int> = []
        var weekdayOfMonth: WeekdayOfMonth?

        init(count: Int = 1, unit: Unit = .week, days: Set<Int> = [], weekdayOfMonth: WeekdayOfMonth? = nil) {
            self.count = count
            self.unit = unit
            self.days = days
            self.weekdayOfMonth = weekdayOfMonth
        }

        init(_ repeats: Repeat, start: Date, in zone: TimeZone) {
            let weekday = Calendar.current(in: zone).component(.weekday, from: start) - 1
            switch repeats {
            case .every(let every): self = every
            case .preset(let preset):
                switch preset {
                case .daily: self.init(unit: .day)
                case .weekdays: self.init(days: Set(1...5))
                case .weekly: self.init()
                case .monthly: self.init(unit: .month)
                case .monthlyWeekday, .monthlyLastWeekday: self.init(unit: .month, weekdayOfMonth: preset.weekday(of: start, in: zone))
                case .yearly: self.init(unit: .year)
                }
            case .never, .custom: self.init()
            }
            if days.isEmpty { days = [weekday] }
        }

        func simplest(start: Date, in zone: TimeZone) -> Repeat {
            var every = self
            if unit != .week { every.days = [] }
            if unit != .month { every.weekdayOfMonth = nil }
            let preset = EventForm.presets.first { preset in
                preset.suits(start, in: zone) && Every(.preset(preset), start: start, in: zone).rule == every.rule
            }
            return preset.map(Repeat.preset) ?? .every(every)
        }

        init?(rule: String) {
            var fields: [String: String] = [:]
            for part in rule.dropFirst("RRULE:".count).split(separator: ";") {
                let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            if fields["WKST"] == "MO" || fields["INTERVAL", default: "1"] == "1" { fields["WKST"] = nil }
            guard let unit = fields["FREQ"].flatMap(Unit.init), Set(fields.keys).isSubset(of: ["FREQ", "INTERVAL", "BYDAY"]) else { return nil }
            let count = fields["INTERVAL"].flatMap(Int.init) ?? 1
            if unit == .month, let day = fields["BYDAY"] {
                guard let weekday = WeekdayOfMonth(rule: day) else { return nil }
                self.init(count: count, unit: unit, weekdayOfMonth: weekday)
                return
            }
            let days = fields["BYDAY"].map { $0.split(separator: ",").map { Self.codes.firstIndex(of: String($0)) } }
            if let days, unit != .week || days.contains(nil) { return nil }
            self.init(count: count, unit: unit, days: Set(days?.compactMap { $0 } ?? []))
        }

        var rule: String {
            var rule = "RRULE:FREQ=\(unit.rawValue)"
            if count > 1 { rule += ";INTERVAL=\(count)" }
            if unit == .week, !days.isEmpty { rule += ";BYDAY=" + days.sorted().map { Self.codes[$0] }.joined(separator: ",") }
            if unit == .month, let weekdayOfMonth { rule += ";BYDAY=" + weekdayOfMonth.rule }
            return rule
        }

        func name(_ unit: Unit) -> String {
            count == 1 ? unit.name : unit.name + "s"
        }

        var short: String {
            let picked = days.sorted().map { Calendar.current.shortWeekdaySymbols[$0] }
            if count > 1 { return "Every \(count) \(name(unit))" }
            if unit == .week, picked.count > 1 { return picked.count > 3 ? "\(picked.count) days a week" : picked.joined(separator: ", ") }
            return switch unit { case .day: "Daily"; case .week: "Weekly"; case .month: "Monthly"; case .year: "Yearly" }
        }

        var hidesDays: Bool { unit == .month ? weekdayOfMonth != nil : unit == .week && days.count > (count > 1 ? 0 : 3) }

        var text: String {
            let every = count == 1 ? "Every \(name(unit))" : "Every \(count) \(name(unit))"
            if unit == .month, let weekdayOfMonth { return (count == 1 ? "Monthly" : every) + " on the " + weekdayOfMonth.name }
            guard unit == .week, !days.isEmpty else { return every }
            return every + " on " + days.sorted().map { Calendar.current.shortWeekdaySymbols[$0] }.joined(separator: ", ")
        }
    }

    struct Guest: Hashable {
        let email: String
        var name: String
        var optional: Bool

        init(email: String, name: String, optional: Bool = false) {
            self.email = email.lowercased()
            self.name = name
            self.optional = optional
        }

        static func isEmail(_ text: String) -> Bool { text.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s]+/) != nil }

        var initials: String {
            guard !name.contains("@") else { return email.first.map { String($0).uppercased() } ?? "" }
            return name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        }
    }

    struct GuestRights: Equatable {
        var change: Bool
        var invite: Bool
        var seeOthers: Bool

        var text: String {
            let rights = [(change, "change this"), (invite, "invite others"), (seeOthers, "see who's coming")].filter(\.0).map(\.1)
            return rights.isEmpty ? "Guests can only reply" : "Guests can " + rights.formatted(.list(type: .and))
        }
    }

    struct Place {
        let name: String
        let detail: String?

        init(_ location: String) {
            let link = MeetingLink.find(in: location), place = MeetingLink.remove(from: location)
            let address = link.map { String($0.absoluteString.dropFirst("https://".count)) }
            let parts = place.split(separator: ", ", maxSplits: 1).map(String.init)
            name = parts.first ?? link.flatMap { MeetingLink.service(of: $0) ?? $0.host() } ?? location
            let details = [parts.count > 1 ? parts[1] : nil, address].compactMap(\.self)
            detail = details.isEmpty ? nil : details.joined(separator: "\n")
        }
    }

    static let presets: [RepeatPreset] = [.daily, .weekdays, .weekly, .monthly, .monthlyWeekday, .monthlyLastWeekday, .yearly]
    static let quickReminders = [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]
    static let mostReminders = 5
    static let colors: [(id: String, name: String, hex: UInt32)] = [
        ("3", "Grape", 0x6F63D9), ("1", "Lavender", 0x8B9BE8), ("9", "Blueberry", 0x5496EE), ("7", "Peacock", 0x2E9FC4),
        ("2", "Sage", 0x5FB3A1), ("10", "Basil", 0x42B780), ("5", "Banana", 0xE8AA25), ("6", "Tangerine", 0xE07A2F),
        ("11", "Tomato", 0xD9493C), ("4", "Flamingo", 0xD9468A), ("8", "Graphite", 0x7C818E),
    ]
    static let choices = ["3", "9", "10", "5", "4"].compactMap { id in colors.first { $0.id == id } }

    static func offered(with hex: String?) -> [(hex: String, name: String)] {
        let offered = choices.map { (hex: String(format: "#%06X", $0.hex), name: $0.name) }
        guard let hex, !offered.contains(where: { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }) else { return offered }
        return offered + [(hex, "Current color")]
    }

    var title: String
    var repeats: Repeat {
        didSet { if repeats == .never { ends = .never } }
    }
    var ends: RepeatEnd
    var zone: TimeZone
    var endZone: TimeZone
    var calendar: String
    var location: String
    var notes: String
    var guests: [Guest]
    var rights: GuestRights
    var meet: Bool
    var zoom: Bool
    var reminders: [Int]
    var savedReminders: [Reminder]
    var busy: Bool
    var kind: Event.Kind
    var visibility: Event.Visibility
    var color: String?

    init(_ event: Event, rules: [String], start: Date, defaults: [Reminder]) {
        title = event.summary ?? ""
        zone = event.start.zone ?? .current
        endZone = event.end.zone ?? zone
        ends = RepeatEnd(rules: rules, in: zone)
        repeats = Self.repeating(Self.repeatLines(rules).map(RepeatEnd.removed), start: start, in: zone)
        calendar = event.calendar ?? ""
        location = event.location ?? ""
        notes = event.notes
        guests = (event.attendees ?? []).map { Guest(email: $0.email, name: $0.displayName ?? $0.email, optional: $0.optional == true) }
        rights = GuestRights(change: event.guestsCanModify ?? false, invite: event.guestsCanInviteOthers ?? true, seeOthers: event.guestsCanSeeOtherGuests ?? true)
        meet = event.videoLink != nil
        zoom = event.zoomMeeting != nil && MeetingLink.find(in: location) != nil
        savedReminders = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : event.start.isDay ? [] : defaults
        reminders = Self.minutes(savedReminders)
        busy = event.transparency != .free
        kind = event.eventType ?? .default
        visibility = event.visibility ?? .default
        color = event.colorId
    }

    var link: URL? { MeetingLink.find(in: location) }

    var callName: String? {
        meet && !zoom ? "Meet" : link.map { MeetingLink.service(of: $0) ?? "Link" } ?? (zoom ? "Zoom" : nil)
    }

    mutating func removeCall() {
        if meet, !zoom { return meet = false }
        zoom = false
        location = MeetingLink.remove(from: location)
    }

    @MainActor mutating func addCall(meet allowsMeet: Bool = true) {
        guard callName == nil else { return }
        if accountStore.makesZoomLinks {
            zoom = true
        } else if let own = preferences.saved.meetingLink { location = MeetingLink.add(own, to: location) } else { meet = allowsMeet }
    }

    mutating func follow(allDay: Bool) {
        busy = !allDay
        let usual = Self.minutes(savedReminders)
        if reminders == (allDay ? usual : []) { reminders = allDay ? [] : usual }
    }

    var blockName: String? {
        switch kind {
        case .focusTime: "Focus time"
        case .outOfOffice: "Out of office"
        default: nil
        }
    }

    func zone(of times: EventStore.Sketch) -> TimeZone { times.allDay ? .current : zone }

    func copying(_ event: Event, start: Date) -> EventForm {
        var copy = EventForm(event, rules: [], start: start, defaults: savedReminders)
        copy.calendar = calendar
        copy.guests = []
        if copy.zoom { copy.removeCall() }
        copy.rights = rights
        copy.savedReminders = savedReminders
        return copy
    }

    func edit(from initial: EventForm, rules: [String], times: EventStore.Sketch, initialTimes: EventStore.Sketch, new: Bool) -> EventEdit {
        var edit = EventEdit()
        if new || title != initial.title { edit.title = title.trimmingCharacters(in: .whitespaces) }
        if location != initial.location { edit.location = location }
        if notes != initial.notes { edit.description = notes }
        edit.setTimes(
            start: times.start, end: times.end, allDay: times.allDay,
            from: new ? nil : (initialTimes.start, initialTimes.end, initialTimes.allDay), zone: zone(of: times))
        if new || !times.allDay && (zone != initial.zone || edit.start != nil && zone != .current) { edit.startZone = zone(of: times) }
        if !times.allDay, new || endZone != initial.endZone { edit.endZone = endZone }
        let current = Self.repeatLines(rules).map(RepeatEnd.removed)
        let lines = switch repeats {
        case .custom: current
        default: repeats.rule(start: times.start, in: zone(of: times)).map { [$0] } ?? []
        }
        if repeats != initial.repeats && (new || lines != current) { edit.recurrence = lines }
        if current.isEmpty, !lines.isEmpty, ends != initial.ends { edit.recurrence = lines }
        if repeats != .never, edit.recurrence != nil || ends != initial.ends { edit.ends = ends }
        if new || calendar != initial.calendar { edit.calendar = calendar }
        let before = Dictionary(initial.guests.map { ($0.email, $0.optional) }) { first, _ in first }, after = Set(guests.map(\.email))
        let added = guests.filter { before[$0.email] == nil }, switched = guests.filter { before[$0.email] == !$0.optional }
        edit.invite(added.filter { !$0.optional }.map(\.email), optional: added.filter(\.optional).map(\.email))
        edit.guests += switched.filter { !$0.optional }.map(\.email)
        edit.optionalGuests += switched.filter(\.optional).map(\.email)
        if new || rights.change != initial.rights.change { edit.guestsCanModify = rights.change }
        if new || rights.invite != initial.rights.invite { edit.guestsCanInviteOthers = rights.invite }
        if new || rights.seeOthers != initial.rights.seeOthers { edit.guestsCanSeeOtherGuests = rights.seeOthers }
        edit.removeGuests = initial.guests.map(\.email).filter { !after.contains($0) }
        if meet != initial.meet { edit.meet = meet }
        let keepsZoom = zoom && (link == nil || link == initial.link)
        if keepsZoom != initial.zoom || keepsZoom && link == nil { edit.zoom = keepsZoom }
        if reminders != Self.minutes(savedReminders) {
            edit.reminders = Event.Reminders(useDefault: false, overrides: reminders.flatMap { minutes in
                let saved = savedReminders.filter { $0.minutes == minutes }
                return saved.isEmpty ? [Reminder(argument: "popup:\(minutes)")!] : saved
            })
        }
        if new || busy != initial.busy { edit.availability = busy ? .busy : .free }
        if new, blockName != nil, !times.allDay, guests.isEmpty {
            (edit.kind, edit.availability) = (kind, .busy)
            edit.autoDecline = .declineNone
        }
        if new || visibility != initial.visibility { edit.visibility = visibility }
        if color != initial.color { edit.colorId = color ?? "" }
        return edit
    }

    func repeatDetail(_ times: EventStore.Sketch, owned: Bool) -> String? {
        guard let short = repeats.short else { return nil }
        let full = !owned || repeats.hidesDays
        let text = full ? repeats.text(start: times.start, in: zone(of: times)) : short
        return ends == .never && !full ? nil : ends.added(to: text)
    }

    mutating func follow(from old: DateComponents, to new: DateComponents, initial: EventForm) {
        guard let before = Calendar.current.date(from: old), let first = Calendar.current.date(from: new) else { return }
        if repeats != initial.repeats { repeats.follow(from: before, to: first) }
        if ends != initial.ends, let last = ends.lastDay(in: .current), last < first { ends = .day(of: first, in: .current) }
    }

    private static func repeatLines(_ rules: [String]) -> [String] { rules.filter { $0.hasPrefix("RRULE:") } }

    static func repeating(_ lines: [String], start: Date, in zone: TimeZone = .current) -> Repeat {
        if lines.isEmpty { return .never }
        guard lines.count == 1 else { return .custom }
        let every = Every(rule: lines[0])
        let rule = every?.rule ?? lines[0]
        if let preset = presets.first(where: { $0.suits(start, in: zone) && $0.rule(starting: start, in: zone) == rule }) { return .preset(preset) }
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

    var alertText: String { Self.alertText(reminders) }

    static func alertText(_ reminders: [Int]) -> String {
        reminders.map(reminderName).joined(separator: ", ") + (reminders.contains { $0 > 0 } ? " before" : "")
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

    static func clock(_ date: Date, in zone: TimeZone = .current) -> String {
        date.clock(in: zone)
    }

    static func length(_ start: Date, _ end: Date) -> String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    static func relativeDay(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return day(date)
    }

    static func day(_ date: Date, in zone: TimeZone = .current, weekday: Bool = true) -> String {
        var calendar = Calendar.current
        calendar.timeZone = zone
        let short = Date.FormatStyle(timeZone: zone).month(.abbreviated).day()
        let style = weekday ? short.weekday(.abbreviated) : short
        return date.formatted(calendar.isDate(date, equalTo: .now, toGranularity: .year) ? style : style.year())
    }
}

extension RepeatEnd {
    func added(to text: String) -> String {
        switch self {
        case .never: text
        case .on: "\(text) until \(name)"
        case .after: "\(text), \(name)"
        }
    }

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
