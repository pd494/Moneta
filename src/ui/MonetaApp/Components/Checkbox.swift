import SwiftUI

struct Checkbox: View {
    let done: Bool
    var ink: Color?
    var mark = Color.white
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 4.2)
            .strokeBorder(done ? Color.clear : ink ?? Color.muted.opacity(0.6), lineWidth: 1.2)
            .background(done ? ink ?? Color.violet : .clear, in: .rect(cornerRadius: 4.2))
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(mark)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .frame(width: Grid.mark, height: Grid.mark)
            .animation(.press, value: done)
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(TapGesture().onEnded(toggle))
            .hotReload()
    }
}
