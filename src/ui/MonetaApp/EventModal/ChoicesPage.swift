import SwiftUI

struct ChoicesPage: View {
    @Binding var form: EventForm
    @Binding var customRepeat: Bool
    @Binding var moreBelow: Bool
    @Binding var height: CGFloat
    let panel: EventEditor.Panel
    let start: Date
    let footer: CGFloat
    let accent: Color
    let back: () -> Void
    let picked: () -> Void

    var body: some View {
        SlidingPage(title: title, footer: footer, moreBelow: $moreBelow, height: $height, back: back) { choices }.hotReload()
    }

    private var title: String {
        if panel == .alerts { return "Remind me" }
        return customRepeat ? "Custom repeat" : "Repeat"
    }

    private var choices: some View {
        Group {
            if panel == .alerts { alerts } else {
                RepeatPicker(repeats: $form.repeats, customizing: $customRepeat, start: start, accent: accent, picked: picked)
            }
        }
    }

    private var alerts: some View {
        let full = form.reminders.count >= (eventStore.isOutlook(form.calendar) ? 1 : EventForm.mostReminders)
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
