import SwiftUI

struct NewTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @FocusState private var focused: Bool

    private var prompt: String { newTodo(added == 0 ? "New to-do" : "Add another") }

    var body: some View {
        HStack(spacing: 12) {
            Checkbox(done: false) {}
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            TodoField(prompt: prompt, title: $title, submit: add)
                .focused($focused)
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
        .floatingCard()
        .onAppear { focused = true }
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

@MainActor private func newTodo(_ prompt: String) -> String {
    todoStore.category.list == nil ? prompt : "\(prompt) in \(todoStore.category.name)"
}

private struct TodoField: View {
    let prompt: String
    @Binding var title: String
    let submit: () -> Void

    var body: some View {
        TextField(prompt, text: $title, axis: .vertical)
            .lineLimit(1...5)
            .font(.allo(16, weight: 500))
            .foregroundStyle(Color.cardInk)
            .submitLabel(.done)
            .onChange(of: title) { old, typed in
                guard typed.contains(where: \.isNewline) else { return }
                let key = typed.count == old.count + 1
                title = typed.split(whereSeparator: \.isNewline).joined(separator: key ? "" : " ")
                if key || typed.last?.isNewline == true { submit() }
            }
            .hotReload()
    }
}

struct BlankTodo: View {
    @FocusState.Binding var typing: Bool
    let inline: Bool
    let start: () -> Void
    @State private var title = ""
    @State private var added = 0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(typing ? Color.violet : .hint)
                .frame(width: TodoList.box, height: TodoList.box)
                .accessibilityHidden(true)
            TodoField(prompt: newTodo("New to-do"), title: $title) {
                typing = !title.isEmpty
                add()
            }
            .focused($typing)
            .allowsHitTesting(inline)
            .padding(.vertical, 12)
        }
        .padding(.horizontal, TodoList.side)
        .frame(minHeight: TodoList.row)
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
        .contentShape(.rect)
        .onTapGesture(perform: start)
        .onChange(of: typing) { _, typing in if !typing { add() } }
        .sensoryFeedback(.impact(weight: .light), trigger: added)
        .hotReload()
    }

    private func add() {
        guard !title.isEmpty else { return }
        todoStore.add(title)
        title = ""
        added += 1
    }
}
