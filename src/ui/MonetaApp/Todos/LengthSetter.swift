import Moneta
import SwiftUI

struct LengthSetter: View {
    @MainActor static let design = Design("Length", count: 3)
    static let longest = 240
    static let step = 5
    private static let quick = [15, 30, 60, 120]

    @Binding var minutes: Int?
    let title: String
    let tone: Tone

    var body: some View {
        VStack(spacing: 18) {
            Group {
                switch Self.design.pick {
                case 0: LengthDial(minutes: $minutes, tone: tone)
                case 1: LengthRuler(minutes: $minutes, tone: tone)
                default: LengthBlock(minutes: $minutes, title: title, tone: tone)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Length")
            .accessibilityValue(minutes.map(Todo.length) ?? "Not set")
            .accessibilityAdjustableAction { direction in
                let now = minutes ?? 0
                if direction == .decrement || now < Self.longest { minutes = Self.snapped(Double(now + (direction == .increment ? Self.step : -Self.step))) }
            }
            picks
            DesignSwitch(only: Self.design)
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
            Button { withAnimation(.change) { minutes = nil } } label: { Image(systemName: "xmark").pill(Color.muted, fill: Color.chipFill) }
                .opacity(minutes == nil ? 0 : 1)
                .disabled(minutes == nil)
                .accessibilityLabel("Remove the length")
        }
        .buttonStyle(PressStyle())
    }
}

private struct LengthText: View {
    let minutes: Int?
    let size: CGFloat
    var ink = Color.cardInk

    var body: some View {
        Text(minutes.map(Todo.length) ?? "Not set")
            .font(.text(size, weight: 600, digits: true))
            .foregroundStyle(minutes == nil ? Color.muted : ink)
            .contentTransition(.numericText(value: Double(minutes ?? 0)))
            .animation(.change, value: minutes)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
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
            LengthText(minutes: minutes, size: 26).padding(.horizontal, Self.band + 22)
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

private struct LengthRuler: View {
    private static let gap: CGFloat = 13
    private static let marks = Array(stride(from: 0, through: LengthSetter.longest, by: LengthSetter.step))

    @Binding var minutes: Int?
    let tone: Tone
    @State private var mark: Int?
    @State private var sliding = false

    init(minutes: Binding<Int?>, tone: Tone) {
        _minutes = minutes
        self.tone = tone
        _mark = State(initialValue: Self.mark(for: minutes.wrappedValue))
    }

    private static func mark(for minutes: Int?) -> Int { LengthSetter.snapped(Double(minutes ?? 0)) ?? 0 }

    var body: some View {
        VStack(spacing: 18) {
            LengthText(minutes: minutes, size: 40)
            GeometryReader { space in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Self.marks, id: \.self) { tick($0) }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, (space.size.width - Self.gap) / 2, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
                .scrollPosition(id: $mark, anchor: .center)
                .scrollIndicators(.hidden)
                .onScrollPhaseChange { _, phase in sliding = phase == .interacting || phase == .decelerating }
            }
            .frame(height: 74)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
            .overlay(alignment: .top) { Capsule().fill(tone.faint).frame(width: 4, height: 48).allowsHitTesting(false) }
        }
        .padding(.top, 6)
        .onChange(of: mark) { if sliding, let mark { minutes = mark == 0 ? nil : mark } }
        .onChange(of: minutes) {
            let next = Self.mark(for: minutes)
            if mark != next { withAnimation(.settle) { mark = next } }
        }
        .hotReload()
    }

    private func tick(_ minute: Int) -> some View {
        let hour = minute % 60 == 0, half = minute % 30 == 0
        return Capsule()
            .fill(Color.soft.opacity(half ? 0.9 : 0.45))
            .frame(width: 2, height: hour ? 36 : half ? 28 : 18)
            .padding(.top, 6)
            .frame(width: Self.gap, height: 74, alignment: .top)
            .overlay(alignment: .bottom) {
                if half, minute > 0 {
                    Text(hour ? "\(minute / 60) hr" : "\(minute % 60)").font(.text(12, weight: 600, digits: true)).foregroundStyle(Color.muted).fixedSize()
                }
            }
    }
}

private struct LengthBlock: View {
    private static let hour: CGFloat = 60
    private static let labels: CGFloat = 44

    @Binding var minutes: Int?
    let title: String
    let tone: Tone
    @State private var pulled: Double?
    @State private var from: Double?
    @GestureState private var held = false

    private var amount: Double { pulled ?? Double(min(minutes ?? 0, LengthSetter.longest)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<5) { hour in
                HStack(spacing: 8) {
                    Text(hour == 0 ? "Start" : "\(hour) hr").font(.text(12, weight: 400, digits: true)).foregroundStyle(Color.muted).frame(width: Self.labels - 8, alignment: .trailing)
                    Rectangle().fill(Color.hairline).frame(height: 1)
                }
                .frame(height: 16)
                .offset(y: CGFloat(hour) * Self.hour)
            }
            block
                .frame(height: max(28, amount / 60 * Self.hour), alignment: .top)
                .contentShape(Rectangle().inset(by: -14))
                .highPriorityGesture(pull)
                .padding(.leading, Self.labels)
                .offset(y: 8)
        }
        .frame(height: 4 * Self.hour + 24, alignment: .top)
        .padding(.trailing, 6)
        .onChange(of: held) { _, held in
            if !held {
                from = nil
                withAnimation(.change) { pulled = nil }
            }
        }
        .hotReload()
    }

    private var block: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.text(14, weight: 600)).foregroundStyle(tone.ink(.accepted)).lineLimit(1)
            Spacer(minLength: 0)
            LengthText(minutes: minutes, size: 14, ink: tone.ink(.accepted)).fixedSize()
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.top, 5)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(tone.block.opacity(minutes == nil ? 0.5 : 1), in: shape)
        .overlay(alignment: .leading) { Capsule().fill(tone.faint).frame(width: 3).padding(.vertical, 5).padding(.leading, 4) }
        .overlay(alignment: .bottom) {
            Capsule()
                .fill(tone.faint)
                .frame(width: held ? 44 : 32, height: 6)
                .offset(y: 3)
                .animation(.pop, value: held)
        }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($held) { _, held, _ in held = true }
            .onChanged { value in
                let start = from ?? amount
                from = start
                guard value.translation.height != 0 else { return }
                let next = min(max(start + value.translation.height / Self.hour * 60, 0), Double(LengthSetter.longest))
                if LengthSetter.snapped(next) != LengthSetter.snapped(amount) { minutes = LengthSetter.snapped(next) }
                pulled = next
            }
    }
}
