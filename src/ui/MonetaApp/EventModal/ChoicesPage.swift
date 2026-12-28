import SwiftUI

struct ChoicesPage: View {
    static let header: CGFloat = 70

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
        VStack(alignment: .leading, spacing: 0) {
            Button(action: back) {
                HStack(spacing: 14) {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.muted).frame(width: 22)
                    Text(title).font(.allo(21, weight: 600)).foregroundStyle(Color.cardInk)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Back")
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 8)
            ScrollView {
                choices
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall in withAnimation(.snappy(duration: 0.3)) { height = tall } }
                    .padding(.leading, 48)
                    .padding(.trailing, 18)
                    .padding(.bottom, footer)
            }
            .tracksMoreBelow($moreBelow)
            .overlay(alignment: .bottom) { BottomFade(visible: moreBelow) }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.white)
        .hotReload()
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
