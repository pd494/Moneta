import Moneta
import SwiftUI

struct ChoicesPage: View {
    private static let list = "list"

    @Binding var form: EventForm
    @Binding var customRepeat: Bool
    @Binding var moreBelow: Bool
    @Binding var height: CGFloat
    let panel: EventEditor.Panel
    @Binding var times: EventStore.Sketch
    let ownZone: TimeZone
    let footer: CGFloat
    let tone: Tone
    var focus: FocusState<EventEditor.Field?>.Binding
    let keepTyping: () -> Void
    let findTime: FindTimeList
    let back: () -> Void
    let picked: () -> Void
    @State private var choosingEnd = false
    @State private var zoneQuery = ""
    @State private var zones: ZoneSearch?

    var body: some View {
        ScrollViewReader { proxy in
            SlidingPage(title: title, footer: footer, moreBelow: $moreBelow, height: $height, back: back) {
                if panel.picksZone { zoneField }
            } content: {
                choices.id(Self.list)
            }
                .onChange(of: zoneQuery) { proxy.scrollTo(Self.list, anchor: .top) }
                .onChange(of: endRows) {
                    Task {
                        try? await Task.sleep(for: EventEditor.panelSettle)
                        if choosingEnd { withAnimation(.change) { proxy.scrollTo(Self.list, anchor: .bottom) } }
                    }
                }
        }
        .task { if panel.picksZone { zones = await ZoneSearch.load() } }
        .hotReload()
    }

    private var accent: Color { tone.faint }

    private var minutes: Binding<Int?> {
        Binding { Int(times.end.timeIntervalSince(times.start) / 60) } set: { minutes in
            if let minutes { times.end = times.start + Double(minutes * 60) }
        }
    }

    private var title: String {
        switch panel {
        case .alerts: "Remind me"
        case .zone: "Time zone"
        case .endZone: "End time zone"
        case .findTime: "Find a time"
        case .length: "How long it takes"
        default: customRepeat ? "Custom repeat" : "Repeat"
        }
    }

    private var start: Date { times.start }

    private var zoneField: some View {
        Line(symbol: "magnifyingglass", tint: accent) {
            HStack(spacing: 10) {
                InlineField(text: $zoneQuery, prompt: "Search city or country", accent: accent, focus: focus, field: .zone)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onReturn(in: $zoneQuery) { text in
                        if !text.trimmingCharacters(in: .whitespaces).isEmpty, let first = zones?.places(matching: text).first { pick(first.zone) }
                    }
                if !zoneQuery.isEmpty {
                    ClearButton { zoneQuery = "" }.frame(width: 24, height: 24)
                }
            }
        }
        .padding(.horizontal, 12)
    }

    private func pick(_ zone: TimeZone) {
        ZonePicker.remember(zone)
        let start = panel == .endZone ? form.zone : zone
        let end = panel == .endZone || form.endZone == form.zone ? zone : form.endZone
        times.keepWallTime(from: (form.zone, form.endZone), to: (start, end))
        (form.zone, form.endZone) = (start, end)
        picked()
    }

    @ViewBuilder private var choices: some View {
        switch panel {
        case .alerts: alerts
        case .findTime: findTime
        case .length: LengthSetter(minutes: minutes, tone: tone, removable: false)
        case .zone, .endZone: ZonePicker(query: zoneQuery, search: zones, picked: panel == .endZone ? form.endZone : form.zone, own: ownZone, accent: accent, pick: pick)
        default: repeats
        }
    }

    private var repeats: some View {
        let zone = form.zone(of: times)
        return VStack(spacing: 0) {
            RepeatPicker(repeats: $form.repeats, customizing: $customRepeat, start: start, zone: zone, weekdaysOfMonth: true, accent: accent, picked: picked)
            if form.repeats != .never {
                Hairline().padding(.horizontal, 6)
                RepeatEnds(ends: $form.ends, open: $choosingEnd, start: start, zone: zone, accent: accent, keepTyping: keepTyping)
            }
        }
    }

    private var endRows: Int {
        guard choosingEnd else { return 0 }
        return switch form.ends { case .never: 1; case .after: 2; case .on: 3 }
    }

    private var alerts: some View {
        let full = form.reminders.count >= (eventStore.isOutlook(form.calendar) ? 1 : EventForm.mostReminders)
        return VStack(spacing: 0) {
            if eventAlerts.denied { AlertsOffRow().overlay(alignment: .bottom) { Hairline(inset: 6) } }
            ReminderChoices(picked: form.reminders, full: full, accent: accent, detail: time) { form.toggleReminder($0) }
        }
    }

    private func time(_ minutes: Int) -> String {
        let time = start - Double(minutes * 60)
        return (Calendar.current.isDate(time, inSameDayAs: start) ? "" : EventForm.day(time) + ", ") + EventForm.clock(time)
    }
}

struct ReminderChoices: View {
    let picked: [Int]
    let full: Bool
    let accent: Color
    var detail: (Int) -> String? = { _ in nil }
    let toggle: (Int) -> Void

    var body: some View {
        ForEach(Set(EventForm.quickReminders + picked).sorted(), id: \.self) { minutes in
            let on = picked.contains(minutes)
            Choice(title: EventForm.reminderText(minutes), detail: detail(minutes), on: on, accent: accent) { toggle(minutes) }
                .disabled(full && !on)
                .opacity(full && !on ? 0.4 : 1)
        }
        .hotReload()
    }
}
