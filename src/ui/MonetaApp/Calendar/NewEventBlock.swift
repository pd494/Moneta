import SwiftUI

struct NewEventBlock: View {
    static let overshoot = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.34, y: 1.56), endControlPoint: UnitPoint(x: 0.64, y: 1))

    let title: String
    let tone: Tone
    let size: CGSize
    let lifted: Bool
    let saved: Bool
    let settles: Int
    var chip = false
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { title.isEmpty ? "New event" : title }
    private var points: CGFloat { chip ? 11 : 10.5 }
    private var rows: [String] {
        chip ? [name] : EventPill.rows(name, in: size.width - 10.5 - EventPill.narrowTrail, font: .allo(points, weight: 650)).map(\.text)
    }

    var body: some View {
        let color = tone.faint
        let still = reduceMotion
        HStack(alignment: chip ? .center : .top, spacing: 0) {
            Capsule()
                .fill(saved ? color : tone.onFaint.opacity(0.7))
                .frame(width: 2.5)
                .padding(.vertical, 4)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { Text($1).lineLimit(1) }
            }
            .font(.allo(points, weight: 650))
            .foregroundStyle(saved ? tone.ink : tone.onFaint)
            .padding(.vertical, chip ? 0 : 4)
            .padding(.leading, chip ? 5 : 4)
            .padding(.trailing, chip ? 0 : EventPill.narrowTrail)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: chip ? .leading : .topLeading)
        }
        .frame(width: size.width, height: size.height)
        .background(saved ? tone.block : color, in: .rect(cornerRadius: chip ? 6 : 9, style: .continuous))
        .overlay(alignment: .bottom) {
            if !saved && !chip {
                Capsule().fill(tone.onFaint.opacity(0.9)).frame(width: 18, height: 4).padding(.bottom, 4)
            }
        }
        .clipShape(.rect(cornerRadius: chip ? 6 : 9, style: .continuous))
        .shadow(color: color.opacity(saved ? 0 : lifted ? 0.45 : 0.33), radius: lifted ? 14 : 9, y: lifted ? 10 : 6)
        .animation(.easeOut(duration: 0.3), value: saved)
        .scaleEffect(lifted && !reduceMotion ? TimeGrid.lift : 1)
        .animation(lifted ? .timingCurve(0.34, 1.56, 0.64, 1, duration: 0.25) : nil, value: lifted)
        .keyframeAnimator(initialValue: 1.0, trigger: settles) { content, scale in
            content.scaleEffect(still ? 1 : scale)
        } keyframes: { _ in
            MoveKeyframe(TimeGrid.lift)
            LinearKeyframe(0.97, duration: 0.225, timingCurve: Self.overshoot)
            LinearKeyframe(1, duration: 0.275, timingCurve: Self.overshoot)
        }
        .scaleEffect(popped || reduceMotion ? 1 : 0.4)
        .opacity(popped ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.6)) { popped = true }
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .hotReload()
    }
}
