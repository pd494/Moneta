import Foundation

public struct EventAlert: Codable, Equatable, Sendable {
    private static let day: TimeInterval = 86_400
    private static let reaches: [TimeInterval] = [7, 28, 112, 448]

    public let id: String
    public let event: String
    public let calendar: String
    public let account: String?
    public let title: String
    public let start: Date
    public let call: URL?
    public private(set) var fires: Date
    public private(set) var body = ""
    public private(set) var snoozed = false
    private let place: String?
    private let allDay: Bool

    public init(_ event: Event, start: Date, fires: Date, zone: TimeZone) {
        self.event = event.id
        self.start = start
        self.fires = fires
        calendar = event.calendar ?? ""
        account = event.account
        id = "\(calendar)|\(event.id)|\(Int(start.timeIntervalSince1970))|\(Int(fires.timeIntervalSince1970))"
        let summary = event.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = summary.isEmpty ? "(No title)" : summary
        call = event.callLink
        place = event.placeName
        allDay = event.start.isDay
        body = wording(in: zone)
    }

    public static func soonest(
        _ limit: Int, of events: [Event], in calendars: [CalendarListEntry], allDay: [String: [Int]] = [:], answeredOnly: Bool = false,
        after now: Date, zone: TimeZone
    ) -> [EventAlert] {
        let defaults = Dictionary(calendars.map { (LoadedCalendars.Source(account: $0.account, calendar: $0.id), $0.defaultReminders ?? []) }) { $1 }
        var leads: [[TimeInterval]] = []
        let items = events.filter { event in
            guard event.account != PhoneCalendars.account, let reminders = defaults[event.source] else { return false }
            if answeredOnly, event.myAnswer == .needsAction { return false }
            let lead = event.start.isDay && event.reminders?.useDefault != false && !event.declined
                ? (allDay[event.calendar ?? ""] ?? []).map { TimeInterval($0 * 60) }
                : Self.leads(of: event, defaults: reminders)
            guard !lead.isEmpty || event.recurringEventId != nil else { return false }
            leads.append(lead)
            return true
        }
        guard let longest = leads.joined().max() else { return [] }
        let occurrences = Occurrences(items, zone: zone)
        var found: [(fires: Date, occurrence: Occurrences.Occurrence)] = []
        for reach in reaches {
            let last = now + reach * day
            found = occurrences.occurrences(in: DateInterval(start: now, end: last + max(longest, 0) + 1)).flatMap { occurrence in
                leads[occurrence.item].map { (occurrence.start - $0, occurrence) }.filter { $0.0 > now && $0.0 <= last }
            }
            if found.count >= limit { break }
        }
        var holidays: Set<String> = []
        return found
            .map { EventAlert(items[$0.occurrence.item], start: $0.occurrence.start, fires: $0.fires, zone: zone) }
            .sorted { ($0.fires, $0.start, $0.id) < ($1.fires, $1.start, $1.id) }
            .filter { !$0.allDay || !HolidayCalendar.isGoogle($0.calendar) || holidays.insert("\($0.title)|\($0.start)|\($0.fires)").inserted }
            .prefix(limit).map(\.self)
    }

    public func snoozed(until fires: Date, zone: TimeZone) -> EventAlert {
        var alert = self
        alert.fires = fires
        alert.snoozed = true
        alert.body = alert.wording(in: zone)
        return alert
    }

    private static func leads(of event: Event, defaults: [Reminder]) -> [TimeInterval] {
        if event.declined { return [] }
        let reminders = event.reminders?.useDefault == false ? event.reminders?.overrides ?? [] : event.start.isDay ? [] : defaults
        return Set(reminders.filter { $0.method == .popup }.map { TimeInterval($0.minutes * 60) }).sorted()
    }

    private func wording(in zone: TimeZone) -> String {
        let days = Calendar.gregorian(zone).days(from: fires, to: start)
        let when = allDay ? "\(days > 0 ? Self.ahead(days) : "Today"), all day" : "\(untilStart(days)) · \(start.clock(in: zone))"
        return [when, place].compactMap(\.self).joined(separator: " · ")
    }

    private func untilStart(_ days: Int) -> String {
        let minutes = Int((start.timeIntervalSince(fires) / 60).rounded())
        if minutes < 0 { return "Started" }
        if minutes == 0 { return "Now" }
        if minutes >= 1440, days > 0 { return Self.ahead(days) }
        let parts = [(minutes / 60, "hour"), (minutes % 60, "minute")].filter { $0.0 > 0 }
        return "In " + parts.map(Self.count).joined(separator: " ")
    }

    private static func ahead(_ days: Int) -> String {
        if days == 1 { return "Tomorrow" }
        return "In " + (days % 7 == 0 ? count(days / 7, "week") : count(days, "day"))
    }

    private static func count(_ number: Int, _ unit: String) -> String {
        "\(number) \(unit)\(number == 1 ? "" : "s")"
    }
}

extension Date {
    public func clock(in zone: TimeZone, locale: Locale = .autoupdatingCurrent, short: Bool = false) -> String {
        let parts = Calendar.gregorian(zone).dateComponents([.hour, .minute], from: self)
        return locale.clock(parts.hour!, parts.minute!, short: short)
    }
}

extension Locale {
    private var fullDayClock: Bool { hourCycle == .zeroToTwentyThree || hourCycle == .oneToTwentyFour }

    public func clock(_ hour: Int, _ minute: Int = 0, short: Bool = false) -> String {
        let digits = String(format: "%02d", minute)
        if fullDayClock { return "\(hour):\(digits)" }
        return "\((hour + 11) % 12 + 1)" + (short && minute == 0 ? "" : ":\(digits)") + (hour < 12 ? " am" : " pm")
    }
}
