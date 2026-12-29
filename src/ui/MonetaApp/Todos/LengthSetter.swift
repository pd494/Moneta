import Moneta
import SwiftUI

struct LengthSetter: View {
    static let longest = 240
    private static let step = 5
    private static let quick = [15, 30, 60, 120]

    @Binding var minutes: Int?
    let tone: Tone
    var removable = true

    var body: some View {
        VStack(spacing: 18) {
            LengthDial(minutes: $minutes, tone: tone)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Length")
                .accessibilityValue(minutes.map(Todo.length) ?? "Not set")
                .accessibilityAdjustableAction { direction in
                    let now = minutes ?? 0
                    if direction == .decrement || now < Self.longest { minutes = Self.snapped(Double(now + (direction == .increment ? Self.step : -Self.step))) }
                }
            picks
        }
        .frame(maxWidth: .infinity)
        .padding(.leading, -36)
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: minutes)
        .hotReload()
    }

    static func snapped(_ minutes: Double) -> Int? {
        let whole = Int((minutes / Double(step)).rounded()) * step
        return whole > 0 ? min(whole, longest) : nil
    }

    private var picks: some View {
        HStack(spacing: 8) {
            ForEach(Self.quick, id: \.self) { length in
                let on = minutes == length
                Button { withAnimation(.change) { minutes = length } } label: {
                    Text(Todo.length(length)).pill(on ? tone.label : Color.chipInk, fill: on ? tone.fill : Color.chipFill)
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if removable, minutes != nil {
                Button { withAnimation(.change) { minutes = nil } } label: { Image(systemName: "xmark").pill(Color.muted, fill: Color.chipFill) }
                    .accessibilityLabel("Remove the length")
                    .transition(.opacity)
            }
        }
        .buttonStyle(PressStyle())
    }
}

private struct LengthDial: View {
    private static let size: CGFloat = 216
    private static let band: CGFloat = 30
    private static let hub: CGFloat = 56

    @Binding var minutes: Int?
    let tone: Tone
    @State private var turned: Double?
    @State private var angle: Double?
    @GestureState private var held = false

    private var amount: Double { turned ?? Double(min(minutes ?? 0, LengthSetter.longest)) }

    var body: some View {
        let lap = amount > 60
        let part = amount > 0 ? (amount - 60 * ((amount / 60).rounded(.up) - 1)) / 60 : 0
        ZStack {
            Circle().stroke(lap ? tone.fill : Color.chipFill, lineWidth: Self.band)
            ForEach(0..<12) { tick in
                Capsule()
                    .fill(Color.soft.opacity(tick % 3 == 0 ? 0.7 : 0.35))
                    .frame(width: 2, height: tick % 3 == 0 ? 8 : 5)
                    .offset(y: Self.band - Self.size / 2 + 2)
                    .rotationEffect(.degrees(Double(tick) * 30))
            }
            Circle()
                .trim(from: 0, to: part)
                .stroke(tone.faint, style: StrokeStyle(lineWidth: Self.band, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(.white)
                .frame(width: Self.band - 8)
                .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                .scaleEffect(held ? 1.15 : 1)
                .offset(y: (Self.band - Self.size) / 2)
                .rotationEffect(.degrees(part * 360))
                .animation(.pop, value: held)
            Text(minutes.map(Todo.length) ?? "Not set")
                .font(.text(26, weight: 600, digits: true))
                .foregroundStyle(minutes == nil ? Color.muted : Color.cardInk)
                .contentTransition(.numericText(value: Double(minutes ?? 0)))
                .animation(.change, value: minutes)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, Self.band + 22)
        }
        .padding(Self.band / 2)
        .frame(width: Self.size, height: Self.size)
        .contentShape(.circle)
        .highPriorityGesture(turn)
        .onChange(of: held) { _, held in
            if !held {
                angle = nil
                withAnimation(.change) { turned = nil }
            }
        }
        .hotReload()
    }

    private var turn: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($held) { _, held, _ in held = true }
            .onChanged { value in
                let x = value.location.x - Self.size / 2, y = value.location.y - Self.size / 2
                guard hypot(x, y) > Self.hub else { return angle = nil }
                let now = atan2(y, x)
                defer { angle = now }
                guard let angle else { return }
                let moved = remainder(now - angle, 2 * .pi)
                let next = min(max(amount + moved / (2 * .pi) * 60, 0), Double(LengthSetter.longest))
                if LengthSetter.snapped(next) != LengthSetter.snapped(amount) { minutes = LengthSetter.snapped(next) }
                turned = next
            }
    }
}
