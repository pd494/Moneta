import Moneta
import SwiftUI

@MainActor let preferences = Preferences()

@MainActor @Observable final class Preferences {
    struct Saved: Codable, Equatable {
        var zone: String?
        var secondZone: String?
        var customDays = 3
        var workingHours = WorkingHours()
        var booking: BookingPage?
        var weekends = true
        var weekNumbers = false
        var fadesPast = true
        var roomyShortEvents = false
        var finishedTodos = true
        var otherCalendar = OtherCalendar.none
        var events = ShownEvents()
        var eventMinutes = 60
        var endsEarly = false
        var addsMeet = false
        var meetingLink: String?
        var guestsCanChange = false
        var guestsCanInvite = true
        var guestsCanSeeOthers = true
        var alerts = true
        var alertSound = true
        var alertsAnsweredOnly = false
        var snoozeMinutes = 5
        var allDayAlerts: [String: [Int]] = [:]
        var live = LiveChoices()
    }

    private static let key = "preferences"

    @ObservationIgnored private var following = false

    var saved = Preferences.stored {
        didSet {
            guard saved != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key)
            if saved.zone != oldValue.zone {
                useZone()
                NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
            }
            if saved.snoozeMinutes != oldValue.snoozeMinutes { eventAlerts.listen() }
            eventStore.redrawAll()
            if !following { send(changedFrom: oldValue) }
        }
    }

    var eventLength: TimeInterval {
        let minutes = saved.eventMinutes
        let early = !saved.endsEarly || minutes < 30 ? 0 : minutes == 30 ? 5 : 10
        return TimeInterval((minutes - early) * 60)
    }

    var secondZone: TimeZone? { saved.secondZone.flatMap(TimeZone.init(identifier:)) }

    var settings: [String: String] {
        let usual = Self.settings(in: Saved())
        var changed = Self.settings(in: saved).filter { usual[$0.key] != $0.value }
        if theme != .system { changed[Appearance.key] = theme.rawValue }
        return changed
    }

    var theme: Appearance { UserDefaults.standard.string(forKey: Appearance.key).flatMap(Appearance.init) ?? .system }

    func setTheme(_ picked: Appearance) {
        let old = theme
        keepTheme(picked)
        todoStore.saveSetting(Appearance.key, picked.rawValue) { [self] in keepTheme(old) }
    }

    private func keepTheme(_ theme: Appearance) { UserDefaults.standard.set(theme.rawValue, forKey: Appearance.key) }

    func clear() {
        keepTheme(.system)
        follow(Saved())
    }

    func follow(_ settings: [String: String]) {
        var latest = saved
        for (key, value) in settings { latest = Self.setting(key, to: value, in: latest) ?? latest }
        if let picked = settings[Appearance.key].flatMap(Appearance.init), picked != theme { keepTheme(picked) }
        follow(latest)
    }

    private func follow(_ latest: Saved) {
        following = true
        saved = latest
        following = false
    }

    private func send(changedFrom old: Saved) {
        let before = Self.settings(in: old), after = Self.settings(in: saved)
        for key in Set(before.keys).union(after.keys) where before[key] != after[key] {
            todoStore.saveSetting(key, after[key] ?? "null") { [self] in follow([key: before[key] ?? "null"]) }
        }
    }

    private static func settings(in saved: Saved) -> [String: String] {
        guard let all = fields(of: saved) else { return [:] }
        return all.compactMapValues { value in
            (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    private static func setting(_ key: String, to value: String, in saved: Saved) -> Saved? {
        guard var all = fields(of: saved), let sent = try? JSONSerialization.jsonObject(with: Data(value.utf8), options: .fragmentsAllowed) else { return nil }
        all[key] = sent
        return self.saved(from: all)
    }

    private static func fields(of saved: Saved) -> [String: Any]? {
        (try? JSONEncoder().encode(saved)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private static func saved(from fields: [String: Any]) -> Saved? {
        (try? JSONSerialization.data(withJSONObject: fields)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    func useZone() { TimeZone.use(saved.zone) }

    private static var stored: Saved {
        let usual = Saved()
        guard let data = UserDefaults.standard.data(forKey: key),
              let defaults = fields(of: usual),
              let kept = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return usual }
        return saved(from: defaults.merging(kept) { $1 }) ?? usual
    }
}

enum OtherCalendar: String, Codable, CaseIterable {
    case none, chinese, hebrew, islamic, indian, persian

    var name: String { rawValue.capitalized }

    private var calendar: Calendar? {
        switch self {
        case .none: nil
        case .chinese: Calendar(identifier: .chinese)
        case .hebrew: Calendar(identifier: .hebrew)
        case .islamic: Calendar(identifier: .islamicUmmAlQura)
        case .indian: Calendar(identifier: .indian)
        case .persian: Calendar(identifier: .persian)
        }
    }

    func day(of date: Date) -> String? {
        guard let calendar else { return nil }
        let day = calendar.component(.day, from: date)
        guard day == 1 else { return "\(day)" }
        return date.formatted(Date.FormatStyle(calendar: calendar).month(.abbreviated))
    }
}
