import Moneta
import SwiftUI

struct LiveSettings: View {
    private static let leads = [0, 5, 10, 15, 30, 60]

    @Binding var choices: LiveChoices
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        Group {
            if live { LivePreview(choices: choices) }
            if !liveEvents.allowed { LiveOffRow() }
            SettingGroup {
                SettingMenu(title: "Show", options: LiveChoices.Kind.allCases, picked: $choices.kind, name: Self.name)
                if live {
                    SettingMenu(title: "Appears", options: Self.leads, picked: $choices.minutesBefore) { $0 == 0 ? "At the start" : "\($0) min before" }
                    SettingLink(title: "Calendars", value: shownCount) { show(.liveCalendars) }
                }
            }
            if live {
                SettingGroup {
                    SettingSwitch(title: "Name beside the time", on: $choices.showsTitle)
                    SettingSwitch(title: "Tap to join", note: "Opens the call instead of the event", on: $choices.tapJoins)
                }
            }
        }
        .hotReload()
    }

    private var live: Bool { choices.kind != .none }

    private var shownCount: String {
        let calendars = LiveCalendars.all
        let shown = calendars.count { !choices.hidden.contains($0.id) }
        return shown == calendars.count ? "All" : "\(shown) of \(calendars.count)"
    }

    private static func name(_ kind: LiveChoices.Kind) -> String {
        switch kind {
        case .all: "Every event"
        case .calls: "Events with a call"
        case .none: "Nothing"
        }
    }
}

struct LiveCalendars: View {
    static var all: [CalendarListEntry] { eventStore.loaded.calendars.filter(eventStore.isShown) }

    var body: some View {
        SettingGroup {
            ForEach(Self.all, id: \.id) { calendar in
                SettingSwitch(title: EventStore.label(calendar), on: Binding { !preferences.saved.live.hidden.contains(calendar.id) } set: { on in
                    if on { preferences.saved.live.hidden.remove(calendar.id) } else { preferences.saved.live.hidden.insert(calendar.id) }
                })
            }
        }
        .hotReload()
    }
}

private struct LivePreview: View {
    private static let camera: CGFloat = 88
    private static let opened = Date.now

    let choices: LiveChoices

    var body: some View {
        HStack(spacing: 0) {
            LiveLeading(state: state)
            Color.clear.frame(width: Self.camera)
            LiveClock(state: state, size: 14).foregroundStyle(.white)
        }
        .padding(.horizontal, 9)
        .frame(height: 37)
        .background(.black, in: .capsule)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .animation(.spring(duration: 0.4, bounce: 0.25), value: choices)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the Dynamic Island")
        .hotReload()
    }

    private var state: EventActivity.ContentState {
        let start = Self.opened + TimeInterval(choices.minutesBefore * 60)
        let event = LiveEvent(
            spot: EventSpot(event: "preview", calendar: "", account: nil, start: start), title: "Coffee with Maya", end: start + 1800,
            color: "#6F63D9", call: URL(string: "https://meet.google.com"))
        return EventActivity.ContentState(event: event, hours: event.hours, started: start <= .now, showsTitle: choices.showsTitle, tapJoins: choices.tapJoins)
    }
}

private struct LiveOffRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingLink(title: "Live Activities are off", value: "Turn on") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            .hotReload()
    }
}
