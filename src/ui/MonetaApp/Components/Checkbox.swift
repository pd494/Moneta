import SwiftUI

struct Checkbox: View {
    let done: Bool
    var ring: Color?
    let toggle: () -> Void

    var body: some View {
        RoundedRectangle(cornerRadius: 4.2)
            .strokeBorder(done ? Color.clear : ring ?? Color.muted.opacity(0.6), lineWidth: 1.2)
            .background(done ? Color.violet : .clear, in: .rect(cornerRadius: 4.2))
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 7.7, weight: .bold)).foregroundStyle(.white)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: Grid.mark, height: Grid.mark)
            .animation(.spring(duration: 0.2, bounce: 0.3), value: done)
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(TapGesture().onEnded(toggle))
            .hotReload()
    }
}
