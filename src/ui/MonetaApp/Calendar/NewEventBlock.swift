import SwiftUI

struct NewEventBlock: View {
    static let overshoot = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.34, y: 1.56), endControlPoint: UnitPoint(x: 0.64, y: 1))

    let title: String
    let tone: Tone
    var detail = ""
    let size: CGSize
    let lifted: Bool
    let saved: Bool
    let settles: Int
    var chip = false
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { title.isEmpty ? "New event" : title }

    var body: some View {
        let still = reduceMotion
        EventPill(title: name, tone: tone, detail: detail, chip: chip, size: size)
            .overlay(alignment: .bottom) {
                if !saved, !chip, size.height > 40 {
                    Capsule().fill(tone.faint).frame(width: 18, height: 4).padding(.bottom, 4)
                }
            }
            .background(Color.canvas, in: .rect(cornerRadius: EventPill.radius(size.height), style: .continuous))
            .animation(.fade, value: saved)
            .scaleEffect(lifted && !reduceMotion ? TimeGrid.lift : 1)
            .animation(lifted ? .pop : nil, value: lifted)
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
                withAnimation(reduceMotion ? .fade : .pop) { popped = true }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .hotReload()
    }
}
