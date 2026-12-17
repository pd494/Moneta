import Moneta
import SwiftUI

struct EventForm: Equatable {
    enum Repeat: Hashable { case never, preset(RepeatPreset), custom }

    struct Guest: Hashable {
        let email: String
        var name: String

        var first: String { name.split(separator: " ").first.map(String.init) ?? email }
    }

    static let presets: [RepeatPreset] = [.daily, .weekdays, .weekly, .monthly, .yearly]
    static let quickReminders = [0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]
    static let mostReminders = 5
    static let longestReminder = 40320
    static let colors: [(id: String, hex: UInt32)] = [("3", 0x6F63D9), ("9", 0x5496EE), ("10", 0x42B780), ("5", 0xE8AA25), ("6", 0xE07A2F), ("4", 0xD9468A)]
    static let visibilities: [(Event.Visibility, String)] = [(.default, "Default"), (.public, "Public"), (.private, "Private")]

    var title: String
    var repeats: Repeat
    var calendar: String
    var location: String
    var notes: String
    var guests: [Guest]
    var meet: Bool
    var reminders: [Int]
    var busy: Bool
    var visibility: Event.Visibility
    var color: String?

    init(_ event: Event, rules: [String], start: Date, defaults: [Reminder]) {
        let lines = rules.filter { $0.hasPrefix("RRULE:") }
        let preset = Self.presets.first { [$0.rule(starting: start, in: .current)] == lines }
        title = event.summary ?? ""
        repeats = lines.isEmpty ? .never : preset.map(Repeat.preset) ?? .custom
        calendar = event.calendar ?? ""
        location = event.location ?? ""
        notes = event.description.map(Self.plain) ?? ""
        guests = (event.attendees ?? []).map { Guest(email: $0.email, name: $0.displayName ?? $0.email) }
        meet = event.videoLink != nil
        let chosen = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : defaults
        reminders = Array(Set(chosen.map(\.minutes))).sorted()
        busy = event.transparency != .free
        visibility = event.visibility ?? .default
        color = event.colorId
    }

    func edit(from initial: EventForm, rules: [String], times: EventStore.Sketch, initialTimes: EventStore.Sketch, new: Bool) -> EventEdit {
        var edit = EventEdit()
        if new || title != initial.title { edit.title = title.trimmingCharacters(in: .whitespaces) }
        if location != initial.location { edit.location = location }
        if notes != initial.notes { edit.description = notes }
        if new || times.start != initialTimes.start || times.end != initialTimes.end || times.allDay != initialTimes.allDay {
            let day = Calendar.current
            edit.allDay = times.allDay
            edit.start = times.allDay ? day.startOfDay(for: times.start) : times.start
            edit.end = times.end
            if times.allDay || initialTimes.allDay { edit.startZone = .current }
        }
        let lines = switch repeats {
        case .never: [String]()
        case .preset(let preset): [preset.rule(starting: times.start, in: .current)] + rules.filter { !$0.hasPrefix("RRULE:") }
        case .custom: rules
        }
        if lines != rules { edit.recurrence = lines }
        if new || calendar != initial.calendar { edit.calendar = calendar }
        let before = Set(initial.guests.map(\.email)), after = Set(guests.map(\.email))
        edit.guests = guests.map(\.email).filter { !before.contains($0) }
        edit.removeGuests = initial.guests.map(\.email).filter { !after.contains($0) }
        if meet != initial.meet { edit.meet = meet }
        if reminders != initial.reminders {
            edit.reminders = Event.Reminders(useDefault: false, overrides: reminders.compactMap { Reminder(argument: "popup:\($0)") })
        }
        if busy != initial.busy { edit.availability = busy ? .busy : .free }
        if visibility != initial.visibility { edit.visibility = visibility }
        if color != initial.color { edit.colorId = color ?? "" }
        return edit
    }

    var moreText: String {
        [busy ? "" : "Free", visibility == .default ? "" : Self.visibilities.first { $0.0 == visibility }?.1 ?? "", color == nil ? "" : "Color"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var colorTint: Color? {
        Self.colors.first { $0.id == color }.map { Color($0.hex) }
    }

    func repeatText(_ repeats: Repeat, start: Date) -> String {
        switch repeats {
        case .never: "Does not repeat"
        case .custom: "Custom"
        case .preset(.daily): "Every day"
        case .preset(.weekdays): "Every weekday"
        case .preset(.weekly): "Every \(start.formatted(.dateTime.weekday(.wide)))"
        case .preset(.monthly): "Monthly on day \(Calendar.current.component(.day, from: start))"
        case .preset(.yearly): "Every \(start.formatted(.dateTime.month(.abbreviated).day()))"
        case .preset: "Custom"
        }
    }

    static func reminderName(_ minutes: Int) -> String {
        guard minutes > 0 else { return "At start" }
        let (count, unit) = minutes % 10080 == 0 ? (minutes / 10080, "week") : minutes % 1440 == 0 ? (minutes / 1440, "day")
            : minutes % 60 == 0 ? (minutes / 60, "hour") : (minutes, "min")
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
