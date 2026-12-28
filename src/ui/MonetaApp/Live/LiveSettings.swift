import Moneta
import SwiftUI

struct LiveSettings: View {
    private static let leads = [0, 5, 10, 15, 30, 60]

    @Binding var choices: LiveChoices
    let show: (SettingChoices.Page) -> Void

    var body: some View {
        Group {
            if live {
                VStack(spacing: 4) {
                    Button(action: liveEvents.showAgain) { LivePreview(choices: choices) }
                        .buttonStyle(PressStyle())
                        .disabled(!liveEvents.allowed)
                        .accessibilityLabel("Preview of the Dynamic Island")
                        .accessibilityHint("Shows it on your Home Screen")
                    if liveEvents.allowed { LiveNote() }
                }
            }
            if !liveEvents.allowed { SettingGroup { LiveOffRow() } }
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
        .task { liveEvents.plan() }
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
        .animation(.pop, value: choices)
        .hotReload()
    }

    private var state: EventActivity.ContentState {
        let event = LiveEvent.sample(from: Self.opened + TimeInterval(choices.minutesBefore * 60))
        return EventActivity.ContentState(event: event, hours: event.hours, started: event.start <= .now, showsTitle: choices.showsTitle, tapJoins: choices.tapJoins)
    }
}

private struct LiveNote: View {
    private static let mostTitle = 40

    var body: some View {
        Text(text)
            .font(.text(13, weight: 400))
            .foregroundStyle(Color.muted)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .frame(maxWidth: .infinity)
            .contentTransition(.opacity)
            .animation(.fade, value: text)
            .hotReload()
    }

    private var text: String {
        if liveEvents.sampling { return "Go to your Home Screen to see it" }
        return switch liveEvents.status {
        case .none: "No events in the next 3 days. Tap to try it."
        case .next(let event, let appears): "\(Self.name(event)) shows \(Self.time(appears)). Tap to try it now."
        case .ready(let event): "Go to your Home Screen to see \(Self.name(event))"
        case .showing(let event): "\(Self.name(event)) is on your Home Screen now"
        case .closed(let event): "You closed \(Self.name(event)). Tap to show it again."
        case .undrawn: "iOS started it but hasn't drawn it. Restart your iPhone, then tap to try again."
        case .failed(let reason): "iOS didn't start it: \(reason) Tap to try again."
        }
    }

    private static func name(_ event: LiveEvent) -> String {
        event.title.count > mostTitle ? "\(event.title.prefix(mostTitle))…" : event.title
    }

    private static func time(_ date: Date) -> String {
        let clock = EventForm.clock(date)
        return Calendar.current.isDateInToday(date) ? "at \(clock)" : "\(date.formatted(.dateTime.weekday(.wide))) at \(clock)"
    }
}

private struct LiveOffRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingLink(title: "Live Activities are off", value: "Turn on") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            .hotReload()
    }
}
