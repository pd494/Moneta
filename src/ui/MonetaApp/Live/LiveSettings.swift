import Moneta
import SwiftUI

struct LiveSettings: View {
    private static let leads = [0, 5, 10, 15, 30, 60]

    @Binding var choices: LiveChoices
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        if choices.kind != .none { LivePreview(choices: choices) }
        if !liveEvents.allowed { LiveOffRow() }
        SettingMenu(title: "Show", note: "Also on your Lock Screen", options: LiveChoices.Kind.allCases, picked: $choices.kind, name: Self.name)
        if choices.kind != .none {
            SettingMenu(title: "Appears", options: Self.leads, picked: $choices.minutesBefore) { $0 == 0 ? "At the start" : "\($0) min before" }
            SettingSwitch(title: "Show the name", note: "Beside the camera, next to the time", on: $choices.showsTitle)
            SettingSwitch(title: "Tap to join", note: "Goes straight to the call instead of the event", on: $choices.tapJoins)
            SettingLink(title: "Calendars", value: shownCount) { show(.liveCalendars) }
        }
    }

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
        let hidden = preferences.saved.live.hidden
        ForEach(Self.all, id: \.id) { calendar in
            let on = !hidden.contains(calendar.id)
            Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: on, accent: .violetInk) {
                preferences.saved.live.hidden.formSymmetricDifference([calendar.id])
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
        .padding(.vertical, 22)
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
        return EventActivity.ContentState(event: event, started: start <= .now, showsTitle: choices.showsTitle, tapJoins: choices.tapJoins)
    }
}

private struct LiveOffRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingLink(title: "Live Activities are off", note: "Turn them on in Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            .hotReload()
    }
}
