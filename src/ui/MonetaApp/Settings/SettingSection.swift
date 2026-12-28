import Moneta
import SwiftUI

enum SettingSection: String, CaseIterable, Identifiable {
    case general, appearance, events, alerts, live

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .events: "Events"
        case .alerts: "Alerts"
        case .live: "Dynamic Island"
        }
    }
}

struct SettingRows: View {
    private static let customDays = Array(2...6)
    private static let lengths = [15, 30, 45, 60, 90, 120]
    private static let snoozes = [5, 10, 15, 30]

    let section: SettingSection
    let show: (SettingChoices.Page) -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    var body: some View {
        @Bindable var preferences = preferences
        Group {
            switch section {
            case .general: general($preferences.saved)
            case .appearance: look($preferences.saved)
            case .events: events($preferences.saved)
            case .alerts: alerts($preferences.saved)
            case .live: LiveSettings(choices: $preferences.saved.live, show: show)
            }
        }
        .hotReload()
    }

    @ViewBuilder private func general(_ saved: Binding<Preferences.Saved>) -> some View {
        SettingGroup {
            SettingLink(title: "Time zone", value: saved.zone.wrappedValue.map(Self.city) ?? "Automatic") { show(.zone) }
            SettingLink(title: "Second time zone", value: saved.secondZone.wrappedValue.map(Self.city) ?? "None") { show(.secondZone) }
        }
        SettingGroup {
            SettingMenu(title: "Week starts on", options: WeekStart.allCases, picked: Binding { eventStore.weekStart } set: { eventStore.setWeekStart($0) }, name: \.name)
            SettingMenu(title: "Custom view", options: Self.customDays, picked: saved.customDays) { "\($0) days" }
        }
    }

    @ViewBuilder private func look(_ saved: Binding<Preferences.Saved>) -> some View {
        SettingGroup { SettingMenu(title: "Theme", options: Appearance.allCases, picked: $appearance, name: \.name) }
        SettingGroup("Calendar") {
            SettingSwitch(title: "Weekends", on: saved.weekends)
            SettingSwitch(title: "Week numbers", on: saved.weekNumbers)
            SettingMenu(title: "Second calendar", options: OtherCalendar.allCases, picked: saved.otherCalendar, name: \.name)
        }
        SettingGroup("Events") {
            SettingSwitch(title: "Declined events", on: saved.events.declined)
            SettingSwitch(title: "Finished to-dos", on: saved.finishedTodos)
            SettingSwitch(title: "Fade past events", on: saved.fadesPast)
            SettingSwitch(title: "Larger short events", on: saved.roomyShortEvents)
        }
    }

    @ViewBuilder private func events(_ saved: Binding<Preferences.Saved>) -> some View {
        SettingGroup("New events") {
            if let home = eventStore.home {
                SettingLink(title: "Calendar", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
            }
            SettingMenu(title: "Length", options: Self.lengths, picked: saved.eventMinutes) { EventForm.length(.distantPast, .distantPast + Double($0 * 60)) }
            SettingSwitch(title: "End a little early", note: "5 or 10 minutes to breathe", on: saved.endsEarly)
            SettingSwitch(title: "Add Google Meet", note: "When there are guests", on: saved.addsMeet)
        }
        SettingGroup("Guests can") {
            SettingSwitch(title: "Change the event", on: Binding { saved.guestsCanChange.wrappedValue } set: { on in
                saved.guestsCanChange.wrappedValue = on
                if on { (saved.guestsCanInvite.wrappedValue, saved.guestsCanSeeOthers.wrappedValue) = (true, true) }
            })
            SettingSwitch(title: "Invite others", on: saved.guestsCanInvite).disabled(saved.guestsCanChange.wrappedValue)
            SettingSwitch(title: "See who's coming", on: saved.guestsCanSeeOthers).disabled(saved.guestsCanChange.wrappedValue)
        }
        SettingGroup("Show") {
            SettingSwitch(title: "Unanswered invitations", on: saved.events.unanswered)
            SettingSwitch(title: "Events from Gmail", on: saved.events.fromGmail)
        }
    }

    @ViewBuilder private func alerts(_ saved: Binding<Preferences.Saved>) -> some View {
        if eventAlerts.denied { AlertsOffRow() }
        SettingGroup {
            SettingSwitch(title: "Event alerts", on: saved.alerts)
            if saved.alerts.wrappedValue {
                SettingSwitch(title: "Sound", on: saved.alertSound)
                SettingSwitch(title: "Only yes and maybe", note: "Skip invitations you haven't answered", on: saved.alertsAnsweredOnly)
                SettingMenu(title: "Snooze", options: Self.snoozes, picked: saved.snoozeMinutes) { "\($0) min" }
            }
        }
    }

    private static func city(_ zone: String) -> String { TimeZone(identifier: zone).map { ZoneSearch.Place($0).city } ?? zone }
}
