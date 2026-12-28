import SwiftUI

struct Checkbox: View {
    let done: Bool
    var tone: Tone?
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 4.2)
            .strokeBorder(done ? Color.clear : tone?.faint ?? Color.muted.opacity(0.6), lineWidth: 1.2)
            .background(done ? tone?.faint ?? Color.violet : .clear, in: .rect(cornerRadius: 4.2))
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(tone?.onFaint ?? .white)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: Grid.mark, height: Grid.mark)
            .animation(.pop, value: done)
            .phaseAnimator(reduceMotion ? [1] : [1, 1.2], trigger: done) { box, scale in
                box.scaleEffect(scale)
            } animation: { scale in
                scale > 1 ? .fade : .pop
            }
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(TapGesture().onEnded(toggle))
            .hotReload()
    }
}
