import Moneta
import SwiftUI

@MainActor let preferences = Preferences()

@MainActor @Observable final class Preferences {
    struct Saved: Codable, Equatable {
        var zone: String?
        var secondZone: String?
        var customDays = 3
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

    var saved = Preferences.stored {
        didSet {
            guard saved != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key)
            if saved.zone != oldValue.zone {
                useZone()
                NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
            }
            if saved.snoozeMinutes != oldValue.snoozeMinutes { eventAlerts.listen() }
            eventStore.preferencesChanged()
        }
    }

    var eventLength: TimeInterval {
        let minutes = saved.eventMinutes
        let early = !saved.endsEarly || minutes < 30 ? 0 : minutes == 30 ? 5 : 10
        return TimeInterval((minutes - early) * 60)
    }

    func useZone() {
        if let zone = saved.zone { setenv("TZ", zone, 1) } else { unsetenv("TZ") }
        NSTimeZone.resetSystemTimeZone()
    }

    private static var stored: Saved {
        let usual = Saved()
        guard let data = UserDefaults.standard.data(forKey: key),
              let encoded = try? JSONEncoder().encode(usual),
              let defaults = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any],
              let kept = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(kept) { $1 })
        else { return usual }
        return (try? JSONDecoder().decode(Saved.self, from: merged)) ?? usual
    }
}

enum OtherCalendar: String, Codable, CaseIterable {
    case none, chinese, hebrew, islamic, indian, persian

    var name: String {
        switch self {
        case .none: "None"
        case .chinese: "Chinese"
        case .hebrew: "Hebrew"
        case .islamic: "Islamic"
        case .indian: "Indian"
        case .persian: "Persian"
        }
    }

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
