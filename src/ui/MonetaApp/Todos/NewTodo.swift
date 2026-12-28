import Moneta
import SwiftUI

struct BlankTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @State private var read: Todo?
    @State private var plain = false
    @FocusState private var typing: Bool

    private var prompt: String { todoStore.category.list == nil ? "New to-do" : "New to-do in \(todoStore.category.name)" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(panes.adding ? Color.violet : .hint)
                    .frame(width: TodoList.box, height: TodoList.box)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    TodoField(prompt: prompt, title: $title) {
                        if title.isEmpty { panes.adding = false } else { add() }
                    }
                    .focused($typing)
                    .allowsHitTesting(typing)
                    if let read, !plain, !read.said.isEmpty { understood(read).transition(.opacity) }
                }
                .padding(.vertical, 12)
            }
            .padding(.horizontal, TodoList.side)
            .frame(minHeight: TodoList.row)
        }
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
        .animation(.easeOut(duration: 0.15), value: read?.said)
        .animation(.easeOut(duration: 0.15), value: plain)
        .task(id: title) {
            guard !title.isEmpty else { return (read, plain) = (nil, false) }
            let found = await todoStore.read(title)
            if !Task.isCancelled { read = found }
        }
        .contentShape(.rect)
        .onTapGesture {
            panes.adding = true
            typing = true
        }
        .onChange(of: panes.adding) { _, adding in if adding { start() } else { stop() } }
        .onChange(of: typing) { _, typing in
            panes.adding = typing
            if !typing { add() }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: added)
        .hotReload()
    }

    private func understood(_ todo: Todo) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(todo.said)
                .font(.allo(13, weight: 600))
                .foregroundStyle(Color.violet)
                .padding(.top, 4)
            Button { plain = true } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.hint)
                    .frame(width: 32, height: 24)
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Keep it as plain text")
        }
    }

    private func start() {
        panes.naming = false
        if !panes.shows(.todos) { panes.go(to: .todos) }
        Task { typing = panes.adding }
    }

    private func stop() {
        guard typing, !panes.naming, eventStore.opened?.new != true else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func add() {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines), kept = plain
        (title, plain) = ("", false)
        guard !typed.isEmpty else { return }
        todoStore.add(typed, plain: kept)
        added += 1
    }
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
    }
}
