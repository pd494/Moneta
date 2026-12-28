import SwiftUI

struct HoldToDelete: View {
    @Binding var wide: Bool
    var name = "event"
    var verb = "delete"
    let delete: () -> Void
    let ask: () -> Void
    @State private var holding = false
    @State private var deletions = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash").font(.system(size: 14, weight: .bold))
            if wide { Text("Hold to \(verb)").font(.allo(14, weight: 600)).fixedSize().transition(.opacity) }
        }
        .foregroundStyle(Color.nowLine)
        .frame(maxWidth: wide ? .infinity : 36, minHeight: 34, maxHeight: 34)
        .background {
            ZStack {
                wide ? Color.nowLine.opacity(0.1) : Color.chipFill
                Color.nowLine.opacity(0.22)
                    .animation(holding ? .linear(duration: 1) : .snappy(duration: 0.25)) {
                        $0.scaleEffect(x: holding ? 1 : 0, anchor: .leading)
                    }
            }
        }
        .clipShape(.capsule)
        .contentShape(.capsule)
        .onLongPressGesture(minimumDuration: 1, maximumDistance: 40, perform: finish, onPressingChanged: press)
        .task(id: holding) {
            guard !holding, wide else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { wide = false }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: holding) { _, holding in holding }
        .sensoryFeedback(.success, trigger: deletions)
        .accessibilityElement()
        .accessibilityLabel("\(verb.capitalized) \(name)")
        .accessibilityHint("Touch and hold to \(verb)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { ask() }
        .hotReload()
    }

    private func press(_ down: Bool) {
        holding = down
        if down { withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { wide = true } }
    }

    private func finish() {
        deletions += 1
        delete()
        holding = false
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { wide = false }
    }
}
