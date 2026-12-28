import Moneta
import SwiftUI

struct RepeatPicker: View {
    @Binding var repeats: EventForm.Repeat
    @Binding var customizing: Bool
    let start: Date
    var zone = TimeZone.current
    var weekdaysOfMonth = false
    let accent: Color
    let picked: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if customizing, let every = repeats.every {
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
                Choice(title: option.text(start: start, in: zone), on: repeats == option, accent: accent) {
                    repeats = option
                    picked()
                }
            }
            Choice(title: "Custom\u{2026}", last: true, on: repeats.every != nil, accent: accent) {
                if repeats.every == nil { repeats = .every(EventForm.Every(days: [Calendar.current(in: zone).component(.weekday, from: start) - 1])) }
                withAnimation(.change) { customizing = true }
            }
        }
    }

    private func slide(_ edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var options: [EventForm.Repeat] {
        let presets = EventForm.presets.filter { preset in
            preset.suits(start, in: zone) && (weekdaysOfMonth || !RepeatPreset.weekdaysOfMonth.contains(preset))
        }
        let options = [.never] + presets.map(EventForm.Repeat.preset)
        return options + (repeats.every != nil || options.contains(repeats) ? [] : [repeats])
    }

    private func editor(_ every: EventForm.Every) -> some View {
        let binding = Binding { every } set: { repeats = .every($0) }
        let units = EventForm.Every.Unit.allCases
        let week = eventStore.weekStart.week.map { $0.rawValue - 1 }
        let count = Binding { every.count } set: { binding.wrappedValue.count = min(max($0, 1), 99) }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text("Every").foregroundStyle(Color.cardInk).fixedSize()
                CountField(name: "Interval", count: count)
                Button { binding.wrappedValue.unit = units[(units.firstIndex(of: every.unit)! + 1) % units.count] } label: {
                    HStack(spacing: 6) {
                        Text(every.name(every.unit)).fixedSize()
                        Image(systemName: "chevron.up.chevron.down").font(.symbol(11, weight: .bold))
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
                    ForEach(week, id: \.self) { day in
                        let on = every.days.contains(day)
                        if day != week.first { Spacer(minLength: 0) }
                        Button {
                            if on { binding.wrappedValue.days.remove(day) } else { binding.wrappedValue.days.insert(day) }
                        } label: {
                            Text(Calendar.current.veryShortWeekdaySymbols[day])
                                .pill(on ? accent : Color.muted, fill: on ? nil : Color.chipFill)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: every.days)
            }
            if every.unit == .month, weekdaysOfMonth { monthDays(binding) }
        }
    }

    private func monthDays(_ every: Binding<EventForm.Every>) -> some View {
        let picked = every.wrappedValue.weekdayOfMonth
        let usual = [nil] + WeekdayOfMonth.choices(for: start, in: zone).map(Optional.some)
        let choices = usual.contains(picked) ? usual : usual + [picked]
        return VStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                Choice(title: choice.map { "On the \($0.name)" } ?? "On day \(Calendar.current(in: zone).component(.day, from: start))",
                       last: choice == choices.last, on: choice == picked, accent: accent) { every.wrappedValue.weekdayOfMonth = choice }
            }
        }
        .padding(.horizontal, -6)
        .sensoryFeedback(.selection, trigger: picked)
    }
}

struct CountField: View {
    let name: String
    @Binding var count: Int

    var body: some View {
        TextField("", value: $count, format: .number)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.text(15, weight: 600, digits: true))
            .frame(minWidth: 24, maxWidth: 44, minHeight: 34, maxHeight: 34)
            .background(Color.chipFill, in: .capsule)
            .accessibilityLabel(name)
            .hotReload()
    }
}
