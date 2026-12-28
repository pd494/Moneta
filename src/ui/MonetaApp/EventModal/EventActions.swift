import Moneta
import SwiftUI

struct EventActions: View {
    @Binding var form: EventForm
    let owned: Bool
    let new: Bool
    let usual: Event.Visibility
    let tone: Tone
    let toggle: (EventEditor.Panel) -> Void
    let edit: (() -> Void) -> Void
    let delete: () -> Void
    let askDelete: () -> Void
    @State private var deleting = false
    @State private var chipsWidth: CGFloat = 0

    var body: some View {
        HStack(spacing: 10) {
            if owned {
                ViewThatFits(in: .horizontal) {
                    chips(repeatText: form.repeats.short)
                    chips(repeatText: nil)
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { chipsWidth = $0 }
                .padding(.trailing, new ? 0 : 46)
                .layoutPriority(1)
            } else {
                Label("View only", systemImage: "eye").pill(Color.muted, fill: .clear).padding(.leading, -10)
            }
            Spacer(minLength: 0)
            busy
            ViewThatFits(in: .horizontal) {
                privacy(named: true)
                privacy(named: false)
            }
        }
        .allowsHitTesting(owned)
        .opacity(deleting ? 0 : 1)
        .overlay(alignment: .leading) {
            if owned, !new {
                HoldToDelete(wide: $deleting, delete: delete, ask: askDelete)
                    .padding(.leading, deleting ? 0 : chipsWidth + 10)
            }
        }
        .animation(.snappy(duration: 0.22), value: form.reminders.count)
        .animation(.snappy(duration: 0.22), value: form.repeats)
        .padding(.horizontal, 6)
        .padding(.top, 20)
        .padding(.bottom, 6)
        .hotReload()
    }

    private func chips(repeatText: String?) -> some View {
        HStack(spacing: 10) {
            let alerts = form.reminders.count
            chip(.alerts, alerts == 0 ? "bell" : "bell.fill", "Alerts", on: alerts > 0, badged: true, value: alerts == 0 ? "None" : form.alertText) {
                Text("\(alerts)").font(.text(10, weight: 700, digits: true))
            }
            chip(.repeats, "arrow.trianglehead.2.clockwise", "Repeat", text: repeatText, on: form.repeats != .never, badged: repeatText == nil, value: form.repeats.short ?? "Never") {
                Image(systemName: "checkmark").font(.symbol(8, weight: .heavy))
            }
        }
    }

    private func chip(_ panel: EventEditor.Panel, _ symbol: String, _ name: String, text: String? = nil, on: Bool, badged: Bool, value: String, @ViewBuilder badge: () -> some View) -> some View {
        Button { edit { toggle(panel) } } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                if let text { Text(text) }
            }
            .pill(on ? tone.label : Color.hint, fill: on ? tone.fill : Color.chipFill)
            .overlay(alignment: .topTrailing) {
                if on, badged {
                    badge()
                        .foregroundStyle(tone.ink)
                        .frame(width: 16, height: 16)
                        .background(tone.block, in: .circle)
                        .overlay { Circle().stroke(Color.card, lineWidth: 1.5) }
                        .offset(x: 3, y: -3)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }

    private var busy: some View {
        Button { edit { withAnimation(.snappy(duration: 0.22)) { form.busy.toggle() } } } label: {
            Text(form.busy ? "Busy" : "Free")
                .contentTransition(.opacity)
                .pill(form.busy ? .red : Color.free, fill: Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: form.busy)
    }

    private static func hides(_ visibility: Event.Visibility) -> Bool { visibility == .private || visibility == .confidential }

    private func privacy(named: Bool) -> some View {
        let hidden = Self.hides(form.visibility)
        let other: Event.Visibility = hidden ? .public : .private
        return Button {
            edit { withAnimation(.snappy(duration: 0.22)) { form.visibility = Self.hides(usual) == hidden ? other : usual } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: hidden ? "lock.fill" : "lock.open.fill")
                    .font(.symbol(12, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                if named { Text(hidden ? "Private" : "Public").contentTransition(.opacity) }
            }
            .pill(hidden ? Color.violetInk : Color.open, fill: Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: hidden)
        .accessibilityLabel("Visibility")
        .accessibilityValue(hidden ? "Private" : "Public")
    }
}
