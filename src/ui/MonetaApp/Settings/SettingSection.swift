import Moneta
import SwiftUI

enum SettingSection: String {
    case appearance, events, alerts, live, time

    var title: String {
        switch self {
        case .live: "Dynamic Island"
        case .time: "Time and week"
        default: rawValue.capitalized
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
            case .appearance: look($preferences.saved)
            case .events: events($preferences.saved)
            case .alerts: alerts($preferences.saved)
            case .live: LiveSettings(choices: $preferences.saved.live, show: show)
            case .time: time($preferences.saved)
            }
        }
        .hotReload()
    }

    @ViewBuilder private func time(_ saved: Binding<Preferences.Saved>) -> some View {
        SettingGroup {
            SettingLink(title: "Time zone", value: saved.zone.wrappedValue.map(ZoneSearch.city) ?? "Automatic") { show(.zone) }
            SettingLink(title: "Second time zone", value: saved.secondZone.wrappedValue.map(ZoneSearch.city) ?? "None") { show(.secondZone) }
        }
        SettingGroup {
            SettingMenu(title: "Week starts on", options: WeekStart.allCases, picked: Binding { eventStore.weekStart } set: { eventStore.setWeekStart($0) }, name: \.name)
            SettingMenu(title: "Custom view", options: Self.customDays, picked: saved.customDays) { "\($0) days" }
        }
        SettingGroup("Working hours") {
            let hours = saved.workingHours.wrappedValue
            SettingMenu(title: "Starts", options: Array(stride(from: 0, to: hours.end, by: 30)), picked: saved.workingHours.start, name: Self.clock)
            SettingMenu(title: "Ends", options: Array(stride(from: hours.start + 30, to: 1440, by: 30)), picked: saved.workingHours.end, name: Self.clock)
            WorkingDays(days: saved.workingHours.days)
            if accountStore.account(.google) != nil {
                SettingLink(title: "Booking page", value: saved.wrappedValue.booking?.on == true ? "On" : "Off") { show(.booking) }
            }
        }
    }

    private static func clock(_ minutes: Int) -> String { Locale.autoupdatingCurrent.clock(minutes / 60, minutes % 60) }

    @ViewBuilder private func look(_ saved: Binding<Preferences.Saved>) -> some View {
        ThemePicker(picked: Binding { appearance } set: { preferences.setTheme($0) })
        if liveDesign.hasValues {
            SettingGroup {
                SettingSwitch(title: "Live design", on: Binding { liveDesign.isOn } set: { liveDesign.isOn = $0 })
            }
        }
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
        if eventAlerts.denied { SettingChoiceCard { AlertsOffRow() } }
        SettingGroup {
            SettingSwitch(title: "Event alerts", on: saved.alerts)
            if saved.alerts.wrappedValue {
                SettingSwitch(title: "Sound", on: saved.alertSound)
                SettingSwitch(title: "Only yes and maybe", note: "Skip invitations you haven't answered", on: saved.alertsAnsweredOnly)
                SettingMenu(title: "Snooze", options: Self.snoozes, picked: saved.snoozeMinutes) { "\($0) min" }
            }
        }
    }
}

private struct WorkingDays: View {
    @Binding var days: [Int]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(eventStore.weekStart.week, id: \.self) { day in
                let on = days.contains(day.rawValue)
                Button { toggle(day.rawValue) } label: {
                    Text(day.letter)
                        .font(.text(15, weight: on ? 600 : 400))
                        .foregroundStyle(on ? Color.violetInk : Color.muted)
                        .frame(width: 38, height: 38)
                        .background(on ? Color.violetWash : .clear, in: .circle)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(day.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .sensoryFeedback(.selection, trigger: days)
        .hotReload()
    }

    private func toggle(_ day: Int) {
        guard days != [day] else { return }
        days = days.contains(day) ? days.filter { $0 != day } : (days + [day]).sorted()
    }
}
