import Moneta
import SwiftUI

struct BlankTodo: View {
    let panes: Panes
    @State private var title = ""
    @State private var added = 0
    @State private var closed = 0
    @State private var read: TodoSentence?
    @State private var plain: [String] = []
    @State private var autoSchedule = false
    @FocusState private var typing: Bool

    private var prompt: String { todoStore.category.list == nil ? "New to-do" : "New to-do in \(todoStore.category.name)" }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.symbol(16, weight: .heavy))
                    .foregroundStyle(Color.violetInk)
                    .frame(width: TodoList.box, height: TodoList.box)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    TodoField(prompt: prompt, title: $title) {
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
            }
            .padding(.horizontal, TodoList.side)
            .frame(minHeight: TodoList.row)
            if !title.isEmpty, read?.todo.due?.timed != true, eventStore.home != nil, todoStore.category.id != Category.reminders.id {
                Button {
                    autoSchedule.toggle()
                    if autoSchedule { TodoJudge.prepare() }
                } label: {
                    Text("Auto schedule").pill(autoSchedule ? .violetInk : .chipInk, fill: autoSchedule ? nil : .chipFill)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(autoSchedule ? .isSelected : [])
                .sensoryFeedback(.selection, trigger: autoSchedule)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, TodoList.side + TodoList.box + 12)
                .padding(.bottom, 6)
                .transition(.opacity)
            }
        }
        .animation(.fade, value: title.isEmpty)
        .overlay(alignment: .bottom) { Hairline(inset: TodoList.side + TodoList.box + 12).padding(.trailing, TodoList.side) }
        .animation(.fade, value: read?.guessedDate)
        .task(id: [title] + plain) {
            guard !title.isEmpty else { return read = nil }
            let found = await todoStore.read(title, plain: plain)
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
            guard !typing else { return }
            add()
            closed += 1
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
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines), kept = plain, auto = autoSchedule
        (title, plain, autoSchedule) = ("", [], false)
        guard !typed.isEmpty else { return }
        todoStore.add(typed, plain: kept, autoSchedule: auto)
        added += 1
    }
}

private struct TodoField: View {
    let prompt: String
    @Binding var title: String
    let submit: () -> Void

    var body: some View {
        TextField("", text: $title, prompt: Text(prompt).foregroundStyle(Color.muted), axis: .vertical)
            .lineLimit(1...5)
            .font(.text(16, weight: 700))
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
