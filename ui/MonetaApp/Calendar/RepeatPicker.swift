import SwiftUI

struct RepeatPicker: View {
    @Binding var form: EventForm
    @Binding var customizing: Bool
    let start: Date
    let accent: Color
    let picked: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if customizing, let every = form.every {
                editor(every).padding(.horizontal, 6).padding(.bottom, 8).transition(slide(.trailing))
            } else {
                choices.transition(slide(.leading))
            }
        }
        .clipped()
        .hotReload()
    }

    private var choices: some View {
        VStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Choice(title: form.repeatText(option, start: start), on: form.repeats == option, accent: accent) {
                    form.repeats = option
                    picked()
                }
            }
            Choice(title: "Custom\u{2026}", last: true, on: form.every != nil, accent: accent) {
                if form.every == nil { form.repeats = .every(EventForm.Every(days: [Calendar.current.component(.weekday, from: start) - 1])) }
                withAnimation(.snappy(duration: 0.22)) { customizing = true }
            }
        }
    }

    private func slide(_ edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var options: [EventForm.Repeat] {
        [.never] + EventForm.presets.map(EventForm.Repeat.preset) + (form.repeats == .custom ? [.custom] : [])
    }

    private func editor(_ every: EventForm.Every) -> some View {
        let binding = Binding { every } set: { new in form.repeats = .every(new) }
        let units = EventForm.Every.Unit.allCases
        let count = Binding { every.count } set: { binding.wrappedValue.count = min(max($0, 1), 99) }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text("Every").foregroundStyle(Color.cardInk).fixedSize()
                TextField("", value: count, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.allo(15, weight: 600, digits: true))
                    .frame(minWidth: 24, maxWidth: 44, minHeight: 34, maxHeight: 34)
                    .background(Color.chipFill, in: .capsule)
                    .accessibilityLabel("Interval")
                Button { binding.wrappedValue.unit = units[(units.firstIndex(of: every.unit)! + 1) % units.count] } label: {
                    HStack(spacing: 6) {
                        Text(every.name(every.unit)).fixedSize()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .pill(accent)
                }
                .buttonStyle(PressStyle())
                .fixedSize()
                .accessibilityLabel("Unit \(every.name(every.unit))")
                .accessibilityHint("Tap to change the unit")
                Spacer(minLength: 0)
                Stepper("Interval", value: count, in: 1...99).labelsHidden()
            }
            .font(.row)
            if every.unit == .week {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { day in
                        let on = every.days.contains(day)
                        Button {
                            if on { binding.wrappedValue.days.remove(day) } else { binding.wrappedValue.days.insert(day) }
                        } label: {
                            Text(Calendar.current.veryShortWeekdaySymbols[day])
                                .pill(on ? accent : Color.muted, fill: on ? nil : Color.chipFill)
                        }
                        .buttonStyle(PressStyle())
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: every.days)
            }
        }
    }
}
