import Moneta
import SwiftUI

struct LengthSetter: View {
    static let longest = 1440
    private static let step = 15
    private static let quick = [15, 30, 60, 120]

    @Binding var minutes: Int?
    let tone: Tone
    var removable = true
    var most = LengthSetter.longest

    var body: some View {
        VStack(spacing: 18) {
            LengthDial(minutes: $minutes, tone: tone, shortest: removable ? 0 : Double(Self.step), most: Double(most))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Duration")
                .accessibilityValue(minutes.map(Self.text) ?? "Not set")
                .accessibilityAdjustableAction { direction in
                    let next = Self.snapped(min(Double(minutes ?? 0) + Double(direction == .increment ? Self.step : -Self.step), Double(most)))
                    if next != nil || removable { minutes = next }
                }
            picks
        }
        .frame(maxWidth: .infinity)
        .padding(.leading, -36)
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: minutes)
        .hotReload()
    }

    static func text(_ minutes: Int) -> String { minutes == longest ? "All day" : Todo.length(minutes) }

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
                    .accessibilityLabel("Remove the duration")
                    .transition(.opacity)
            }
        }
        .buttonStyle(PressStyle())
    }
}

private struct LengthDial: View {
    private static let size: CGFloat = 176
    private static let band: CGFloat = 28
    private static let hub: CGFloat = 40

    @Binding var minutes: Int?
    let tone: Tone
    let shortest: Double
    let most: Double
    @State private var turned: Double?
    @State private var angle: Double?
    @GestureState private var held = false

    private var part: Double { turned ?? share(of: Double(minutes ?? 0)) }

    private var curve: Double { log(most / 60) / log(4) }

    private func share(of minutes: Double) -> Double { pow(min(max(minutes, 0), most) / most, 1 / curve) }

    private func amount(at part: Double) -> Double { most * pow(part, curve) }

    var body: some View {
        ZStack {
            Ring(part: 1, band: Self.band)
                .fill(Color.chipFill.shadow(.inner(color: .black.opacity(0.1), radius: 2, y: 1)))
            Ring(part: part, band: Self.band)
                .fill(
                    LinearGradient(colors: [tone.faint.mix(with: .white, by: 0.14), tone.faint.mix(with: .black, by: 0.06)], startPoint: .top, endPoint: .bottom)
                        .shadow(.inner(color: .white.opacity(0.55), radius: 1.5, y: 2))
                        .shadow(.inner(color: .black.opacity(0.28), radius: 2.5, y: -2.5))
                )
            Circle()
                .fill(Color.white.shadow(.inner(color: .black.opacity(0.12), radius: 1.5, y: -1.5)).shadow(.drop(color: .black.opacity(0.22), radius: 2, y: 1)))
                .frame(width: Self.band - 8)
                .scaleEffect(held ? 1.12 : 1)
                .rotationEffect(.degrees(part * -360))
                .offset(y: (Self.band - Self.size) / 2)
                .rotationEffect(.degrees(part * 360))
                .animation(.press, value: held)
            Text(minutes.map(LengthSetter.text) ?? "Not set")
                .font(.text(22, weight: 600, digits: true))
                .foregroundStyle(minutes == nil ? Color.muted : Color.cardInk)
                .contentTransition(.numericText(value: Double(minutes ?? 0)))
                .animation(.change, value: minutes)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, Self.band + 10)
        }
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
                let next = min(max(part + remainder(now - angle, 2 * .pi) / (2 * .pi), share(of: shortest)), 1)
                let length = LengthSetter.snapped(amount(at: next))
                if length != LengthSetter.snapped(amount(at: part)) { minutes = length }
                turned = next
            }
    }
}

private struct Ring: Shape {
    var part: Double
    let band: CGFloat

    var animatableData: Double {
        get { part }
        set { part = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard part > 0 else { return Path() }
        let line = rect.insetBy(dx: band / 2, dy: band / 2)
        guard part < 1 else { return Path(ellipseIn: line).strokedPath(StrokeStyle(lineWidth: band)) }
        var arc = Path()
        arc.addArc(center: CGPoint(x: line.midX, y: line.midY), radius: line.width / 2, startAngle: .degrees(-90), endAngle: .degrees(part * 360 - 90), clockwise: false)
        return arc.strokedPath(StrokeStyle(lineWidth: band, lineCap: .round))
    }
}
