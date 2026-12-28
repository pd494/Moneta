import SwiftUI

struct ChoicesPage: View {
    private static let bottom = "bottom"

    @Binding var form: EventForm
    @Binding var customRepeat: Bool
    @Binding var moreBelow: Bool
    @Binding var height: CGFloat
    let panel: EventEditor.Panel
    let start: Date
    let zone: TimeZone
    let footer: CGFloat
    let accent: Color
    let keepTyping: () -> Void
    let back: () -> Void
    let picked: () -> Void
    @State private var choosingEnd = false

    var body: some View {
        ScrollViewReader { proxy in
            SlidingPage(title: title, footer: footer, moreBelow: $moreBelow, height: $height, back: back) { choices.id(Self.bottom) }
                .onChange(of: endRows) {
                    Task {
                        try? await Task.sleep(for: EventEditor.panelSettle)
                        if choosingEnd { withAnimation(.snappy(duration: 0.22)) { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
                    }
                }
        }
        .hotReload()
    }

    private var title: String {
        if panel == .alerts { return "Remind me" }
        return customRepeat ? "Custom repeat" : "Repeat"
    }

    private var choices: some View {
        Group {
            if panel == .alerts { alerts } else { repeats }
        }
    }

    private var repeats: some View {
        VStack(spacing: 0) {
            RepeatPicker(repeats: $form.repeats, customizing: $customRepeat, start: start, zone: zone, weekdaysOfMonth: true, accent: accent, picked: picked)
            if form.repeats != .never {
                Hairline(inset: 6)
                RepeatEnds(ends: $form.ends, open: $choosingEnd, start: start, zone: zone, accent: accent, keepTyping: keepTyping)
            }
        }
    }

    private var endRows: Int {
        guard choosingEnd else { return 0 }
        return switch form.ends { case .never: 1; case .after: 2; case .on: 3 }
    }

    private var alerts: some View {
        let full = form.reminders.count >= EventForm.mostReminders
        return VStack(spacing: 0) {
            ForEach(Set(EventForm.quickReminders + form.reminders).sorted(), id: \.self) { minutes in
                let on = form.reminders.contains(minutes)
                Choice(title: EventForm.reminderText(minutes), detail: time(minutes), on: on, accent: accent) { form.toggleReminder(minutes) }
                    .disabled(full && !on)
                    .opacity(full && !on ? 0.4 : 1)
            }
        }
    }

    private func time(_ minutes: Int) -> String {
        let time = start - Double(minutes * 60)
        return (Calendar.current.isDate(time, inSameDayAs: start) ? "" : EventForm.day(time) + ", ") + EventForm.clock(time)
    }
}
