import Moneta
import SwiftUI

struct TodoRow: View {
    let todo: Todo
    var lined = true
    let open: (Todo) -> Void

    var body: some View {
        let done = todoStore.isDone(todo)
        TodoLine(todo: todo)
            .rowDivider(lined)
            .contentShape(.rect)
            .opacity(todoStore.carried?.todo.id == todo.id ? 0.25 : 1)
            .onTapGesture { open(todo) }
            .accessibilityElement(children: .combine)
            .accessibilityValue(details(done: done))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(todo) }
            .accessibilityAction(named: done ? "Mark as not done" : "Mark as done") { todoStore.toggle(todo) }
            .accessibilityActions {
                ForEach(todoStore.lists.filter { $0.list != todo.listId && todoStore.accepts(todo, in: $0.id) }) { list in
                    Button("Move to \(list.name)") { todoStore.move(todo, to: list.id) }
                }
            }
            .hotReload()
    }

    private func details(done: Bool) -> String {
        let steps = todoStore.steps(of: todo)
        let finished = steps.isEmpty ? nil : "\(steps.count(where: todoStore.isDone)) of \(steps.count) subtasks done"
        return [done ? "Done" : nil, todo.estimateMinutes.map(Todo.length), finished, todo.priority.map { "\($0.name) priority" }, todoStore.category(of: todo).name]
            .compactMap(\.self).joined(separator: ", ")
    }
}

private struct TodoLine: View {
    let todo: Todo

    var body: some View {
        let done = todoStore.isDone(todo), overdue = todoStore.isOverdue(todo)
        HStack(spacing: 0) {
            check(done)
            HStack(spacing: 10) {
                Text(todo.title)
                    .font(.text(16, weight: 500))
                    .foregroundStyle(overdue ? Color.muted : .cardInk)
                    .strikethrough(done)
                    .lineLimit(3)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TodoMarks(todo: todo)
                TodoTime(todo: todo, faded: overdue)
            }
            .opacity(done ? 0.45 : 1)
        }
        .padding(.trailing, TodoList.side)
        .frame(minHeight: TodoList.row)
        .fixedSize(horizontal: false, vertical: true)
        .hotReload()
    }

    private func check(_ done: Bool) -> some View {
        Checkbox(done: done) { todoStore.toggle(todo) }
            .scaleEffect(TodoList.box / Grid.mark)
            .frame(width: TodoList.box, height: TodoList.box)
            .padding(.leading, TodoList.side)
            .padding(.trailing, 12)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .highPriorityGesture(TapGesture().onEnded { todoStore.toggle(todo) })
    }
}

private struct TodoMarks: View {
    let todo: Todo

    var body: some View {
        if todo.priority == .high || todo.repeat != nil {
            HStack(spacing: 6) {
                if todo.priority == .high { Image(systemName: "flag.fill").accessibilityHidden(true) }
                if let cadence = todo.cadence.short { Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("Repeats, \(cadence)") }
            }
            .font(.symbol(11, weight: .semibold))
            .foregroundStyle(Color.hint)
        }
    }
}

private struct TodoTime: View {
    let todo: Todo
    let faded: Bool

    var body: some View {
        let block = eventStore.drawn.blocks[todo.id]
        Group {
            if let block {
                Text(short(block, timed: true))
                    .accessibilityLabel("On your calendar \(Due.name(block)), \(EventForm.clock(block))")
            } else if let due = todo.due {
                Text(short(due.start, timed: due.timed))
            }
        }
        .font(.text(13, weight: 500))
        .foregroundStyle(faded ? Color.hint : .muted)
        .lineLimit(1)
        .fixedSize()
        .hotReload()
    }

    private func short(_ date: Date, timed: Bool) -> String {
        timed && Calendar.current.isDateInToday(date) ? EventForm.clock(date) : Due.name(date)
    }
}

struct TodoHeader: View {
    static let height: CGFloat = 44

    let category: Category
    let count: Int
    let first: Bool

    var body: some View {
        let open = !todoStore.isFolded(category), sliding = todoStore.sliding, held = sliding?.id == category.id, divided = !first && sliding == nil
        HStack(spacing: 6) {
            CategoryIcon(category: category, size: 13).foregroundStyle(Color.muted)
            Text(category.name).foregroundStyle(Color.cardInk)
            if !open { Text(count, format: .number).foregroundStyle(Color.hint).transition(.opacity) }
            Spacer(minLength: 8)
            if sliding == nil { Chevron(open: open, accent: .soft).transition(.opacity) }
        }
        .font(.text(14, weight: 700))
        .lineLimit(1)
        .padding(.horizontal, TodoList.side)
        .frame(height: Self.height)
        .background {
            if held { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.card).shadow(color: .black.opacity(0.14), radius: 6, y: 2).padding(.horizontal, 6) }
        }
        .padding(.top, divided ? 10 : 0)
        .overlay(alignment: .top) { if divided { Color.gridLine.frame(height: 1).padding(.top, 5) } }
        .offset(y: held ? sliding?.shift ?? 0 : 0)
        .contentShape(.rect)
        .onTapGesture { fold() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(category.name)
        .accessibilityValue(open ? "Shown" : "Hidden, \(count)")
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityAction { fold() }
        .accessibilityActions { moves }
        .hotReload()
    }

    @ViewBuilder private var moves: some View {
        if let index = todoStore.lists.firstIndex(where: { $0.id == category.id }) {
            if index > 0 { Button("Move up") { move(to: index - 1) } }
            if index < todoStore.lists.count - 1 { Button("Move down") { move(to: index + 1) } }
        }
    }

    private func fold() {
        withAnimation(.snappy(duration: 0.25)) { todoStore.fold(category) }
    }

    private func move(to index: Int) {
        withAnimation(.snappy(duration: 0.25)) { todoStore.reorder(category.id, to: index) }
    }
}

struct FinishedTodos: View {
    let todos: [Todo]
    let first: Bool
    let open: (Todo) -> Void

    var body: some View {
        let alone = todoStore.category.id == Category.completed.id
        Group {
            if !todos.isEmpty, todoStore.sliding == nil {
                if !alone { TodoHeader(category: .completed, count: todos.count, first: first) }
                if alone || !todoStore.isFolded(.completed) {
                    ForEach(todos) { FinishedTodo(todo: $0, open: open) }
                }
            }
        }
        .hotReload()
    }
}

extension View {
    func rowDivider(_ shown: Bool = true) -> some View {
        overlay(alignment: .bottom) { if shown { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) } }
    }
}

private struct FinishedTodo: View {
    let todo: Todo
    let open: (Todo) -> Void

    var body: some View {
        HStack(spacing: 0) {
            TodoRow(todo: todo, lined: false, open: open)
            button("arrow.uturn.backward", "Restore") { todoStore.toggle(todo) }
            button("trash", "Delete") {
                popups.ask(PopupQuestion(title: "Delete this to-do?", choices: [PopupChoice(title: "Delete", destructive: true) { todoStore.delete(todo) }]))
            }
        }
        .padding(.trailing, TodoList.side - 12)
        .hotReload()
    }

    private func button(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.symbol(14, weight: .semibold))
                .foregroundStyle(Color.hint)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(name) \(todo.title)")
    }
}
