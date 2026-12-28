import Moneta
import SwiftUI

struct TodoRow: View {
    let todo: Todo
    let open: (Todo) -> Void

    var body: some View {
        let done = todoStore.isDone(todo)
        TodoLine(todo: todo)
            .rowDivider()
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
    let category: Category

    var body: some View {
        HStack(spacing: 6) {
            CategoryIcon(category: category, size: 13).foregroundStyle(Color.muted)
            Text(category.name)
        }
        .font(.text(14, weight: 700))
        .foregroundStyle(Color.cardInk)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .padding(.horizontal, TodoList.side)
        .padding(.top, 18)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .hotReload()
    }
}

struct FinishedTodos: View {
    let todos: [Todo]
    let open: (Todo) -> Void
    @State private var showing = false

    var body: some View {
        Group {
            if !todos.isEmpty {
                Button { withAnimation(.snappy(duration: 0.25)) { showing.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text("Completed").foregroundStyle(Color.muted)
                        Text(todos.count, format: .number).foregroundStyle(Color.hint)
                        Spacer(minLength: 0)
                        Chevron(open: showing, accent: .soft)
                    }
                    .font(.text(13, weight: 700))
                    .padding(.horizontal, TodoList.side)
                    .frame(height: 44)
                    .padding(.top, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityValue(showing ? "Shown" : "Hidden")
                if showing {
                    ForEach(todos) { TodoRow(todo: $0, open: open) }
                }
            }
        }
        .hotReload()
    }
}

extension View {
    func rowDivider() -> some View {
        overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
    }
}
