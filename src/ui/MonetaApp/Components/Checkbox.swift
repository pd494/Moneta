import SwiftUI

struct Checkbox: View {
    let done: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 4.2)
            .strokeBorder(done ? Color.clear : Color.muted.opacity(0.6), lineWidth: 1.2)
            .background(done ? Color.violet : .clear, in: .rect(cornerRadius: 4.2))
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 7.7, weight: .bold)).foregroundStyle(.white)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: Grid.mark, height: Grid.mark)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: done)
            .phaseAnimator(reduceMotion ? [1] : [1, 1.2], trigger: done) { box, scale in
                box.scaleEffect(scale)
            } animation: { scale in
                scale > 1 ? .easeOut(duration: 0.1) : .spring(duration: 0.3, bounce: 0.5)
            }
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(TapGesture().onEnded(toggle))
            .hotReload()
    }
}
