import SwiftUI

struct Toast<Trigger: Hashable>: View {
    let text: String
    let shown: Duration
    let trigger: Trigger
    var undo: (() -> Void)?
    let hide: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1).minimumScaleFactor(0.8)
            if let undo {
                Button { withAnimation(.spring(duration: 0.3), undo) } label: {
                    Text("Undo")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background(Color.canvas.opacity(0.16), in: .capsule)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Undo delete")
            }
        }
        .font(.text(14, weight: 600))
        .foregroundStyle(Color.canvas)
        .padding(.leading, 16)
        .padding(.trailing, undo == nil ? 16 : 6)
        .frame(minHeight: 40)
        .background(Color.cardInk, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture(perform: dismiss)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .task(id: trigger) {
            try? await Task.sleep(for: shown)
            if !Task.isCancelled { dismiss() }
        }
        .hotReload()
    }

    private func dismiss() {
        withAnimation(.spring(duration: 0.3), hide)
    }
}
