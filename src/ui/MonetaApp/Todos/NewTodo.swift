import Moneta
import SwiftUI

struct BlankTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @State private var timing = false
    @State private var time: Date?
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
                TodoField(prompt: prompt, title: $title) {
                    if title.isEmpty { panes.adding = false } else { add() }
                }
                .focused($typing)
                .allowsHitTesting(typing)
                .padding(.vertical, 12)
                if panes.adding { TimeButton(open: timing || time != nil) { withAnimation(.snappy(duration: 0.25)) { timing.toggle() } } }
            }
            .padding(.horizontal, TodoList.side)
            .frame(minHeight: TodoList.row)
            if panes.adding, timing {
                MiniDay(title: title, length: Todo(title: title).blockLength, placed: time) { time = time == $0 ? nil : $0 }
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
        .contentShape(.rect)
        .onTapGesture {
            panes.adding = true
            typing = true
        }
        .onChange(of: panes.adding) { _, adding in if adding { start() } else { stop() } }
        .onChange(of: typing) { _, typing in
            panes.adding = typing
            if !typing {
                add()
                (timing, time) = (false, nil)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: added)
        .hotReload()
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
        guard !title.isEmpty else { return }
        if let todo = todoStore.add(title), let time { eventStore.block(todo, at: time) }
        title = ""
        time = nil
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
