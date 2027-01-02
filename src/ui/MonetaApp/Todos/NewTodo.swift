import Moneta
import SwiftUI

struct BlankTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @State private var closed = 0
    @State private var read: TodoSentence?
    @State private var plain: [String] = []
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 12) {
            Checkbox(done: false, ink: Color.muted.opacity(panes.adding ? 0.6 : 0.35)) {}
                .scaleEffect(TodoList.box / Grid.mark)
                .frame(width: TodoList.box, height: TodoList.box)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            HStack(spacing: 10) {
                TodoField(title: $title) {
                    if title.isEmpty { panes.adding = false } else { add() }
                }
                .tints(read?.understood, in: $title, color: .violetInk.opacity(0.14), plain: $plain)
                .focused($typing)
                .allowsHitTesting(typing)
                .id(closed)
                if let date = read?.guessedDate {
                    Text(date).font(.text(13, weight: 500)).foregroundStyle(Color.muted).lineLimit(1).fixedSize().transition(.opacity).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 12)
            IconButton(symbol: "ellipsis", label: "More options", size: 16, ink: .muted, action: showOptions)
                .buttonStyle(PressStyle())
                .padding(.trailing, -12)
                .opacity(panes.adding ? 1 : 0)
                .allowsHitTesting(panes.adding)
        }
        .padding(.horizontal, TodoList.side)
        .frame(minHeight: TodoList.row)
        .overlay(alignment: .bottom) { Hairline(inset: TodoList.side + TodoList.box + 12).padding(.trailing, TodoList.side) }
        .animation(.fade, value: read?.guessedDate)
        .task(id: [title] + plain) {
            guard !title.isEmpty else { return read = nil }
            let found = await todoStore.read(title, plain: plain)
            if !Task.isCancelled { read = found }
        }
        .contentShape(.rect)
        .onTapGesture(perform: begin)
        .accessibilityElement(children: panes.adding ? .contain : .ignore)
        .accessibilityLabel("New to-do")
        .accessibilityAddTraits(panes.adding ? [] : .isButton)
        .accessibilityAction(.default, begin)
        .onChange(of: panes.adding) { _, adding in if adding { start() } else { stop() } }
        .onChange(of: typing) { _, typing in
            panes.adding = typing
            guard !typing else { return }
            if todoStore.draft == nil { add() } else { clear() }
            closed += 1
        }
        .sensoryFeedback(.impact(weight: .light), trigger: added)
        .hotReload()
    }

    private func begin() {
        panes.adding = true
        typing = true
    }

    private func start() {
        panes.naming = false
        if !panes.shows(.todos) { panes.go(to: .todos) }
        Task { typing = panes.adding }
    }

    private func stop() {
        guard typing, !panes.naming, eventStore.opened?.new != true, todoStore.draft == nil else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func showOptions() {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines), kept = plain
        let written = Todo(title: typed, listId: todoStore.home(todoStore.category))
        Task {
            let todo = typed.isEmpty ? written : await todoStore.read(typed, plain: kept)?.todo ?? written
            todoStore.compose(todo)
        }
    }

    private func clear() { (title, plain, read) = ("", [], nil) }

    private func add() {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines), kept = plain
        clear()
        guard !typed.isEmpty else { return }
        todoStore.add(typed, plain: kept)
        added += 1
    }
}

private struct TodoField: View {
    @Binding var title: String
    let submit: () -> Void

    var body: some View {
        TextField("", text: $title, prompt: Text("New to-do").font(.text(16, weight: 500)).foregroundStyle(Color.muted), axis: .vertical)
            .lineLimit(1...5)
            .font(.text(16, weight: 650))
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
