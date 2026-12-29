import SwiftUI

struct HoldToDelete: View {
    @Binding var wide: Bool
    var verb = "delete"
    var name = "event"
    let delete: () -> Void
    let ask: () -> Void
    @State private var holding = false
    @State private var deletions = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "trash").font(.symbol(14, weight: .bold))
            if wide { Text("Hold to \(verb)").font(.text(14, weight: 600)).fixedSize().transition(.opacity) }
        }
        .foregroundStyle(Color.nowLine)
        .frame(maxWidth: wide ? .infinity : 36, minHeight: 34, maxHeight: 34)
        .background {
            ZStack {
                wide ? Color.nowLine.opacity(0.1) : Color.chipFill
                Color.nowLine.opacity(0.22)
                    .animation(holding ? .linear(duration: 1) : .change) {
                        $0.scaleEffect(x: holding ? 1 : 0, anchor: .leading)
                    }
            }
        }
        .clipShape(.capsule)
        .contentShape(.capsule)
        .onLongPressGesture(minimumDuration: 1, maximumDistance: 10, perform: finish, onPressingChanged: press)
        .task(id: holding) {
            guard !holding, wide else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .change) { wide = false }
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
        if down { withAnimation(reduceMotion ? nil : .change) { wide = true } }
    }

    private func finish() {
        deletions += 1
        delete()
        holding = false
        withAnimation(reduceMotion ? nil : .change) { wide = false }
    }
}

struct TitleTrash: View {
    let name: String
    let titleWidth: CGFloat
    @Binding var wide: Bool
    let delete: () -> Void

    var body: some View {
        Color.clear.frame(width: 36, height: 34).overlay(alignment: .trailing) {
            HoldToDelete(wide: $wide, name: name, delete: delete) {
                popups.ask(PopupQuestion(title: "Delete this \(name)?", choices: [PopupChoice(title: "Delete", destructive: true, run: delete)]))
            }
            .frame(width: wide ? titleWidth + 50 : 36)
        }
        .hotReload()
    }
}
