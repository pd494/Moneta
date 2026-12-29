import Moneta
import SwiftUI

struct RepeatPicker: View {
    @Binding var repeats: EventForm.Repeat
    var ends: Binding<RepeatEnd>?
    @Binding var customizing: Bool
    var choosingEnd = Binding.constant(false)
    let start: Date
    var zone = TimeZone.current
    let accent: Color
    var keepTyping: () -> Void = {}
    let picked: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if customizing {
                custom.transition(slide(.trailing))
            } else {
                choices.transition(slide(.leading))
            }
        }
        .clipped()
        .onChange(of: customizing) { choosingEnd.wrappedValue = false }
        .hotReload()
    }

    private var choices: some View {
        let end = ends?.wrappedValue ?? .never
        let usual = end == .never && options.contains(repeats)
        return VStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Choice(title: option.text(start: start, in: zone), on: usual && repeats == option, accent: accent) {
                    repeats = option
                    ends?.wrappedValue = .never
                    picked()
                }
            }
            Choice(title: "Custom", note: usual || repeats == .custom ? nil : end.added(to: repeats.text(start: start, in: zone)), on: !usual, accent: accent) {
                withAnimation(.change) { customizing = true }
            }
        }
    }

    private func slide(_ edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var options: [EventForm.Repeat] {
        [.never] + EventForm.presets.filter { $0.suits(start, in: zone) && offers($0) }.map(EventForm.Repeat.preset)
    }

    private func offers(_ preset: RepeatPreset) -> Bool {
        ends != nil || !RepeatPreset.weekdaysOfMonth.contains(preset)
    }

    private var every: Binding<EventForm.Every> {
        Binding { EventForm.Every(repeats, start: start, in: zone) } set: { repeats = $0.simplest(start: start, in: zone) }
    }

    private var custom: some View {
        VStack(spacing: 0) {
            if repeats == .custom {
                Text("This repeat was set in another app. Changing it here replaces it.")
                    .font(.text(13, weight: 400))
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
            }
            interval
            if every.wrappedValue.unit == .week { weekdays.transition(.opacity) }
            if every.wrappedValue.unit == .month, ends != nil { monthDay.transition(.opacity) }
            if let ends {
                Hairline().padding(.horizontal, 6)
                RepeatEnds(ends: Binding { ends.wrappedValue } set: { end in
                    if repeats == .never, end != .never { repeats = every.wrappedValue.simplest(start: start, in: zone) }
                    ends.wrappedValue = end
                }, open: choosingEnd, start: start, zone: zone, accent: accent, keepTyping: keepTyping)
            }
        }
    }

    private var interval: some View {
        let shown = every.wrappedValue
        let units = EventForm.Every.Unit.allCases.map { unit in
            PopupChoice(title: unit.name.capitalized, on: unit == shown.unit) { withAnimation(.change) { every.wrappedValue.unit = unit } }
        }
        return HStack(spacing: 10) {
            Text("Every").font(.row).foregroundStyle(Color.cardInk)
            PopupMenu(groups: { [units] }) { MenuPill(text: shown.count == 1 ? shown.unit.name : "\(shown.count) \(shown.unit.name)s", accent: accent) }
                .accessibilityLabel("Repeats every")
                .accessibilityValue("\(shown.count) \(shown.unit.name)")
            Spacer(minLength: 8)
            Stepper("Interval", value: every.count, in: 1...max(shown.count, 99)).labelsHidden()
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 48)
    }

    private var weekdays: some View {
        let picked = every.wrappedValue.days
        let week = eventStore.weekStart.week.map { $0.rawValue - 1 }
        return HStack(spacing: 0) {
            ForEach(week, id: \.self) { day in
                let on = picked.contains(day)
                if day != week.first { Spacer(minLength: 0) }
                Button {
                    if !on { every.wrappedValue.days.insert(day) } else if picked.count > 1 { every.wrappedValue.days.remove(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[day])
                        .pill(on ? accent : Color.muted, fill: on ? nil : Color.chipFill)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .sensoryFeedback(.selection, trigger: picked)
    }

    private var monthDay: some View {
        let picked = every.wrappedValue.weekdayOfMonth
        let usual = [nil] + WeekdayOfMonth.choices(for: start, in: zone).map(Optional.some)
        let days = (usual.contains(picked) ? usual : usual + [picked]).map { day in
            PopupChoice(title: name(day), on: day == picked) { every.wrappedValue.weekdayOfMonth = day }
        }
        return HStack(spacing: 10) {
            Text("On the").font(.row).foregroundStyle(Color.cardInk)
            PopupMenu(groups: { [days] }) { MenuPill(text: name(picked), accent: accent) }
                .accessibilityLabel("Day of the month")
                .accessibilityValue(name(picked))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 48)
    }

    private func name(_ day: WeekdayOfMonth?) -> String {
        day?.name ?? NumberFormatter.localizedString(from: Calendar.current(in: zone).component(.day, from: start) as NSNumber, number: .ordinal)
    }
}

private struct MenuPill: View {
    let text: String
    let accent: Color

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
            Image(systemName: "chevron.up.chevron.down").font(.symbol(11, weight: .bold))
        }
        .pill(accent)
        .hotReload()
    }
}
