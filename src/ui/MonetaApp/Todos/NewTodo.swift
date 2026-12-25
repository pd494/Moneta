import SwiftUI

struct NewTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Checkbox(done: false) {}
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            TextField(added == 0 ? "New to-do" : "Add another", text: $title, axis: .vertical)
                .lineLimit(1...5)
                .font(.allo(16, weight: 500))
                .foregroundStyle(Color.cardInk)
                .focused($focused)
                .submitLabel(.done)
                .onChange(of: title) { old, typed in
                    guard typed.contains(where: \.isNewline) else { return }
                    let key = typed.count == old.count + 1
                    title = typed.split(whereSeparator: \.isNewline).joined(separator: key ? "" : " ")
                    if key || typed.last?.isNewline == true { add() }
                }
                .padding(.vertical, 16)
            Button { panes.adding = false } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Close")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .background(.white, in: .rect(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .padding(8)
        .onAppear { focused = true }
        .onChange(of: focused) { _, focused in
            if !focused, title.isEmpty { panes.adding = false }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: added)
        .hotReload()
    }

    private func add() {
        guard !title.isEmpty else { return panes.adding = false }
        todoStore.add(title)
        title = ""
        added += 1
    }
}
