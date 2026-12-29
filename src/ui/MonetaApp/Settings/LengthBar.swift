import SwiftUI

struct LengthBar: View {
    private static let step = 15
    private static let most = 120
    private static let inset: CGFloat = 4

    @Binding var minutes: Int
    @State private var room: CGFloat = 0
    @State private var start: CGFloat?
    @State private var dragged: CGFloat?

    var body: some View {
        let tone = Tone(hex: eventStore.home?.backgroundColor), shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let inside = minutes >= (textSize.isLarge ? 60 : 30)
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Capsule().fill(tone.faint).frame(width: 3, height: 32)
                if inside { length(tone.ink) }
                Spacer(minLength: 0)
                Capsule().fill(tone.ink.opacity(0.35)).frame(width: 4, height: 20)
            }
            .padding(.horizontal, 9)
            .frame(width: dragged ?? width(minutes))
            .frame(maxHeight: .infinity)
            .background(tone.block, in: shape)
            if !inside { length(.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .background(alignment: .leading) { marks }
        .padding(Self.inset)
        .frame(height: 60)
        .background(Color.chipFill, in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect)
        .gesture(Pan(axis: .horizontal, changed: drag))
        .animation(.fade, value: inside)
        .sensoryFeedback(.selection, trigger: minutes)
        .accessibilityElement()
        .accessibilityLabel("Length")
        .accessibilityValue(name)
        .accessibilityAdjustableAction { minutes = Self.held(minutes + ($0 == .increment ? Self.step : -Self.step)) }
        .hotReload()
    }

    private var name: String { EventForm.length(.distantPast, .distantPast + Double(minutes * 60)) }

    private var marks: some View {
        ForEach([30, 60, 90], id: \.self) { mark in
            Capsule().fill(Color.soft.opacity(0.3)).frame(width: 1, height: 24).offset(x: width(mark))
        }
    }

    private func length(_ ink: Color) -> some View {
        Text(name)
            .font(.text(16, weight: 600, digits: true))
            .foregroundStyle(ink)
            .contentTransition(.numericText(value: Double(minutes)))
            .animation(.change, value: minutes)
            .lineLimit(1)
            .fixedSize()
    }

    private func width(_ minutes: Int) -> CGFloat { room * CGFloat(min(minutes, Self.most)) / CGFloat(Self.most) }

    private func drag(_ state: UIGestureRecognizer.State, _ moved: CGFloat, _ speed: CGFloat) {
        switch state {
        case .began, .changed:
            let from = start ?? width(minutes)
            start = from
            let edge = min(max(from + moved, width(Self.step)), room)
            dragged = edge
            minutes = Self.held(Int((edge / room * CGFloat(Self.most / Self.step)).rounded()) * Self.step)
        default:
            start = nil
            withAnimation(.settle) { dragged = nil }
        }
    }

    private static func held(_ minutes: Int) -> Int { min(max(minutes, step), most) }
}
