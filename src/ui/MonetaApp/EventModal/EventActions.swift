import Moneta
import SwiftUI

struct EventActions: View {
    @Binding var form: EventForm
    let owned: Bool
    let blocks: Bool
    let menu: EventMenu?
    let usual: Event.Visibility
    let tone: Tone
    let toggle: (EventEditor.Panel) -> Void
    let edit: (() -> Void) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if owned {
                ViewThatFits(in: .horizontal) {
                    chips(repeatText: form.repeats.short)
                    chips(repeatText: nil)
                }
                .layoutPriority(1)
                menu
            } else {
                Label("View only", systemImage: "eye").pill(Color.muted, fill: .clear).padding(.leading, -10)
            }
            Spacer(minLength: 0)
            busy
            if !form.onPhone {
                ViewThatFits(in: .horizontal) {
                    privacy(named: true)
                    privacy(named: false)
                }
            }
        }
        .allowsHitTesting(owned)
        .animation(.change, value: form.reminders.count)
        .animation(.change, value: form.repeats)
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
            .pill(on ? tone.label : Color.muted, fill: on ? tone.fill : Color.chipFill)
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

    @ViewBuilder private var busy: some View {
        if blocks {
            PopupMenu(groups: { [availability] }) { busyLabel }
        } else if form.blockName == nil {
            busySwitch
        } else {
            busyLabel
        }
    }

    private var availability: [PopupChoice] {
        func choice(_ title: String, busy: Bool, kind: Event.Kind) -> PopupChoice {
            PopupChoice(title: title, on: form.kind == kind && form.busy == busy) { withAnimation(.change) { (form.busy, form.kind) = (busy, kind) } }
        }
        return [
            choice("Busy", busy: true, kind: .default), choice("Free", busy: false, kind: .default),
            choice("Focus time", busy: true, kind: .focusTime), choice("Out of office", busy: true, kind: .outOfOffice),
        ]
    }

    private var busyLabel: some View {
        Text(form.blockName ?? (form.busy ? "Busy" : "Free"))
            .contentTransition(.opacity)
            .pill(Color.chipInk, fill: Color.chipFill)
    }

    private var busySwitch: some View {
        Button { edit { withAnimation(.change) { form.busy.toggle() } } } label: {
            busyLabel
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: form.busy)
    }

    static func hides(_ visibility: Event.Visibility) -> Bool { visibility == .private || visibility == .confidential }

    private func privacy(named: Bool) -> some View {
        let hidden = Self.hides(form.visibility)
        let other: Event.Visibility = hidden ? .public : .private
        return Button {
            edit { withAnimation(.change) { form.visibility = Self.hides(usual) == hidden ? other : usual } }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: hidden ? "lock.fill" : "lock.open.fill")
                    .font(.symbol(12, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                if named { Text(hidden ? "Private" : "Public").contentTransition(.opacity) }
            }
            .pill(Color.chipInk, fill: Color.chipFill)
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.selection, trigger: hidden)
        .accessibilityLabel("Visibility")
        .accessibilityValue(hidden ? "Private" : "Public")
    }
}
