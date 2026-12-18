import SwiftUI

struct ReminderRuler: View {
    private struct Unit {
        let name: String
        let minutes: Int
        let range: ClosedRange<Int>
        let major: Int
        let start: Int
        let word: String
    }

    private static let units = [
        Unit(name: "Minutes", minutes: 1, range: 0...60, major: 5, start: 45, word: "min"),
        Unit(name: "Hours", minutes: 60, range: 1...24, major: 3, start: 3, word: "hour"),
        Unit(name: "Days", minutes: 1440, range: 1...28, major: 7, start: 3, word: "day"),
        Unit(name: "Weeks", minutes: 10080, range: 1...4, major: 1, start: 2, word: "week"),
    ]
    private static let tick: CGFloat = 20

    @Binding var reminders: [Int]
    let surface: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let added: () -> Void
    @State private var unit = 0
    @State private var count: Int? = 45
    @State private var typed = "45"
    @State private var width: CGFloat = 0
    @State private var position = ScrollPosition()
    @State private var dragging = false

    private var current: Unit { Self.units[unit] }
    private var minutes: Int { min(EventForm.longestReminder, (count ?? 0) * current.minutes) }
    private var taken: Bool { reminders.contains(minutes) }
    private var full: Bool { reminders.count >= EventForm.mostReminders }

    var body: some View {
        VStack(spacing: 0) {
            segment
                .padding(.bottom, 14)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("", text: $typed)
                    .keyboardType(.numberPad)
                    .focused(focus, equals: .reminder)
                    .font(.allo(40, weight: 750, digits: true))
                    .tracking(-1.2)
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .tint(Color.violet)
                    .foregroundStyle(Color.cardInk)
                    .onChange(of: typed) { _, text in
                        let value = min(max(Int(text.filter(\.isNumber)) ?? current.range.lowerBound, current.range.lowerBound), current.range.upperBound)
                        if value != count { count = value }
                    }
                Text(words)
                    .font(.allo(16, weight: 600))
                    .foregroundStyle(Color.soft)
            }
            .padding(.bottom, 10)
            ruler
            Button {
                reminders = (reminders + [minutes]).sorted()
                added()
            } label: {
                Text(taken ? "Already added" : full ? "Up to 5 reminders" : "Add reminder")
                    .font(.allo(16, weight: 700))
                    .foregroundStyle(taken || full ? Color.soft : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(taken || full ? Color(0xE9E9EE) : Color.violet, in: .capsule)
            }
            .buttonStyle(PressStyle())
            .disabled(taken || full)
            .padding(.top, 14)
        }
        .onChange(of: count) { _, value in
            guard let value, String(value) != typed else { return }
            typed = String(value)
        }
        .sensoryFeedback(.selection, trigger: count)
        .hotReload()
    }

    private var segment: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.units.enumerated()), id: \.offset) { index, item in
                Button { pick(index) } label: {
                    Text(item.name)
                        .font(.allo(14, weight: 650))
                        .foregroundStyle(index == unit ? Color.cardInk : Color.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if index == unit {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white).shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == unit ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(0xEEEEF2), in: .rect(cornerRadius: 14, style: .continuous))
        .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.25), value: unit)
        .sensoryFeedback(.selection, trigger: unit)
    }

    private var words: String {
        guard minutes > 0 else { return "at start" }
        return current.word + ((count ?? 0) == 1 || current.minutes == 1 ? "" : "s") + " before"
    }

    private var ruler: some View {
        ZStack {
            if width > 0 { track }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .overlay(alignment: .top) {
            Capsule().fill(Color.violet).frame(width: 4, height: 32).padding(.top, 8).allowsHitTesting(false)
        }
        .background(surface, in: .rect(cornerRadius: 22, style: .continuous))
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Reminder time")
        .accessibilityValue("\(count ?? 0) \(words)")
        .accessibilityAdjustableAction { direction in
            let next = (count ?? 0) + (direction == .increment ? 1 : -1)
            if current.range.contains(next) { count = next }
        }
    }

    private var track: some View {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(current.range, id: \.self) { value in
                        let major = value == current.range.lowerBound || value % current.major == 0
                        VStack(spacing: 7) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 1)
                                .fill(major ? Color(0xB8B8BF) : Color(0xD8D8DD))
                                .frame(width: major ? 2.5 : 2, height: major ? 20 : 10)
                            Text(major ? "\(value)" : "")
                                .font(.allo(12, weight: 650, digits: true))
                                .foregroundStyle(Color.soft)
                                .fixedSize()
                                .frame(height: 14)
                        }
                        .padding(.bottom, 10)
                        .frame(width: Self.tick, height: 76)
                        .contentShape(.rect)
                        .onTapGesture { count = value }
                        .id(value)
                    }
                }
                .padding(.horizontal, (width - Self.tick) / 2)
            }
            .scrollTargetBehavior(TickSnap(tick: Self.tick))
            .scrollPosition($position)
            .onScrollGeometryChange(for: Int.self) { geometry in
                Int((geometry.contentOffset.x / Self.tick).rounded())
            } action: { _, step in
                let value = min(max(current.range.lowerBound + step, current.range.lowerBound), current.range.upperBound)
                if dragging, value != count { count = value }
            }
            .onScrollPhaseChange { _, phase in
                dragging = phase == .tracking || phase == .interacting || phase == .decelerating
            }
            .onAppear { place(animated: false) }
            .onChange(of: count) { place(animated: true) }
            .scrollIndicators(.hidden)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25),
                                       .init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
            .id(unit)
    }

    private func place(animated: Bool) {
        guard let count, !dragging else { return }
        let x = CGFloat(count - current.range.lowerBound) * Self.tick
        if animated {
            withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)) { position.scrollTo(x: x) }
        } else {
            position.scrollTo(x: x)
        }
    }

    private func pick(_ index: Int) {
        unit = index
        count = Self.units[index].start
        typed = String(Self.units[index].start)
    }
}

private struct TickSnap: ScrollTargetBehavior {
    let tick: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = (target.rect.origin.x / tick).rounded() * tick
    }
}
