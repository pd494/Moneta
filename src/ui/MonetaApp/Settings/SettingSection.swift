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

    var note: String {
        switch self {
        case .general: "Time zones and your week"
        case .appearance: "Theme and what the calendar shows"
        case .events: "New events, guests and invitations"
        case .alerts: "When Moneta taps you on the shoulder"
        case .live: "What's on now, at the top of your iPhone"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .appearance: "paintbrush.fill"
        case .events: "calendar"
        case .alerts: "bell.fill"
        case .live: "capsule.fill"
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
        SettingGroup {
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
        SettingLink(title: "Time zone", note: saved.zone.wrappedValue == nil ? "Follows your iPhone" : "Stays the same when you travel", value: Self.city(saved.zone.wrappedValue ?? TimeZone.current.identifier)) { show(.zone) }
        SettingLink(title: "Second time zone", note: "Shown beside the hours", value: saved.secondZone.wrappedValue.map(Self.city) ?? "None") { show(.secondZone) }
        SettingMenu(title: "Week starts on", options: WeekStart.allCases, picked: Binding { eventStore.weekStart } set: { eventStore.setWeekStart($0) }, name: \.name)
        SettingMenu(title: "Custom view", note: "Days in the view between Day and Week", options: Self.customDays, picked: saved.customDays) { "\($0) days" }
    }

    @ViewBuilder private func look(_ saved: Binding<Preferences.Saved>) -> some View {
        SettingMenu(title: "Theme", options: Appearance.allCases, picked: $appearance, name: \.name)
        SettingSwitch(title: "Weekends", note: "In the week and month views", on: saved.weekends)
        SettingSwitch(title: "Week numbers", on: saved.weekNumbers)
        SettingSwitch(title: "Declined events", on: saved.events.declined)
        SettingSwitch(title: "Finished to-dos", note: "Their time blocks on the calendar", on: saved.finishedTodos)
        SettingSwitch(title: "Fade past events", on: saved.fadesPast)
        SettingSwitch(title: "Roomy short events", note: "Never smaller than 30 minutes", on: saved.roomyShortEvents)
        SettingMenu(title: "Second calendar", note: "Its dates under ours", options: OtherCalendar.allCases, picked: saved.otherCalendar, name: \.name)
    }

    @ViewBuilder private func events(_ saved: Binding<Preferences.Saved>) -> some View {
        if let home = eventStore.home {
            SettingLink(title: "Calendar for new events", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
        }
        SettingMenu(title: "Length", note: "How long a new event is", options: Self.lengths, picked: saved.eventMinutes) { EventForm.length(.distantPast, .distantPast + Double($0 * 60)) }
        SettingSwitch(title: "End a little early", note: "5 minutes off half an hour, 10 off longer ones", on: saved.endsEarly)
        SettingSwitch(title: "Add Google Meet", note: "When a new event has guests", on: saved.addsMeet)
        SettingSwitch(title: "Guests can change the event", on: Binding { saved.guestsCanChange.wrappedValue } set: { on in
            saved.guestsCanChange.wrappedValue = on
            if on { (saved.guestsCanInvite.wrappedValue, saved.guestsCanSeeOthers.wrappedValue) = (true, true) }
        })
        SettingSwitch(title: "Guests can invite others", on: saved.guestsCanInvite).disabled(saved.guestsCanChange.wrappedValue)
        SettingSwitch(title: "Guests can see who's coming", on: saved.guestsCanSeeOthers).disabled(saved.guestsCanChange.wrappedValue)
        SettingSwitch(title: "Unanswered invitations", note: "Show them before you reply", on: saved.events.unanswered)
        SettingSwitch(title: "Events from Gmail", note: "Flights, bookings and tickets", on: saved.events.fromGmail)
    }

    @ViewBuilder private func alerts(_ saved: Binding<Preferences.Saved>) -> some View {
        if eventAlerts.denied { AlertsOffRow() }
        SettingSwitch(title: "Event alerts", note: "Each calendar has its own times", on: saved.alerts)
        if saved.alerts.wrappedValue {
            SettingSwitch(title: "Sound", on: saved.alertSound)
            SettingSwitch(title: "Only yes and maybe", note: "Skip invitations you haven't answered", on: saved.alertsAnsweredOnly)
            SettingMenu(title: "Snooze", options: Self.snoozes, picked: saved.snoozeMinutes) { "\($0) min" }
        }
    }

    private static func city(_ zone: String) -> String { TimeZone(identifier: zone).map { ZoneSearch.Place($0).city } ?? zone }
}
