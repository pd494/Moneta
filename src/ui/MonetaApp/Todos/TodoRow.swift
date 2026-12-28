import Moneta
import SwiftUI

struct TodoRow: View {
    let todo: Todo
    let open: (Todo) -> Void

    var body: some View {
        let done = todoStore.isDone(todo)
        HStack(spacing: 0) {
            Checkbox(done: done, ring: todo.priority?.tone.faint ?? Color.muted.opacity(0.6)) { todoStore.toggle(todo) }
                .scaleEffect(TodoList.box / Grid.mark)
                .frame(width: TodoList.box, height: TodoList.box)
                .padding(.leading, TodoList.side)
                .padding(.trailing, 12)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .highPriorityGesture(TapGesture().onEnded { todoStore.toggle(todo) })
            VStack(alignment: .leading, spacing: 2) {
                Text(todo.title)
                    .font(.allo(16, weight: 500))
                    .foregroundStyle(Color.cardInk)
                    .strikethrough(done)
                TodoFacts(todo: todo)
            }
            .opacity(done ? 0.45 : 1)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            TodoTime(todo: todo).opacity(done ? 0.45 : 1).padding(.leading, 10)
            if todoStore.category.id == Category.all.id, let category = todoStore.category(of: todo) {
                CategoryIcon(category: category, size: 13).foregroundStyle(category.tone.faint).frame(width: 18).padding(.leading, 12)
            }
        }
        .padding(.trailing, TodoList.side)
        .frame(minHeight: TodoList.row)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, TodoList.side + TodoList.box + 12) }
        .contentShape(.rect)
        .opacity(todoStore.carried?.todo.id == todo.id ? 0.25 : 1)
        .onTapGesture { open(todo) }
        .accessibilityElement(children: .combine)
        .accessibilityValue([done ? "Done" : nil, todo.priority.map { "\($0.name) priority" }, todoStore.category(of: todo)?.name].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(todo) }
        .accessibilityAction(named: done ? "Mark as not done" : "Mark as done") { todoStore.toggle(todo) }
        .accessibilityActions {
            ForEach(todoStore.lists.filter { $0.list != todo.listId }) { list in
                Button("Move to \(list.name)") { todoStore.move(todo, to: list.id) }
            }
        }
        .hotReload()
    }
}

private struct TodoTime: View {
    let todo: Todo

    var body: some View {
        Group {
            if let block = eventStore.drawn.blocks[todo.id] {
                Text(short(block, timed: true) ?? "")
                    .foregroundStyle(Color.violet)
                    .accessibilityLabel("On your calendar \(Due.name(block)), \(EventForm.clock(block))")
            } else if let due = todo.due, let text = short(due.start, timed: due.timed) {
                Text(text).foregroundStyle(todoStore.section(of: todo) == .overdue ? Color.nowLine : .muted)
            }
        }
        .font(.allo(13, weight: 600))
        .lineLimit(1)
        .fixedSize()
        .hotReload()
    }

    private func short(_ date: Date, timed: Bool) -> String? {
        guard Calendar.current.isDateInToday(date) else { return Due.name(date) }
        return timed ? EventForm.clock(date) : nil
    }
}

private struct TodoFacts: View {
    let todo: Todo

    var body: some View {
        let steps = todoStore.steps(of: todo)
        let done = steps.count(where: todoStore.isDone)
        if todo.estimateMinutes != nil || todo.repeat != nil || !steps.isEmpty {
            HStack(spacing: 8) {
                if let minutes = todo.estimateMinutes { Text(Todo.length(minutes)) }
                if !steps.isEmpty { Text("\(done)/\(steps.count)").accessibilityLabel("\(done) of \(steps.count) subtasks done") }
                if todo.repeat != nil {
                    Image(systemName: "arrow.trianglehead.2.clockwise").font(.system(size: 11, weight: .semibold)).accessibilityLabel("Repeats")
                }
            }
            .font(.allo(13, weight: 500))
            .foregroundStyle(Color.muted)
            .lineLimit(1)
        }
    }
}

struct TodoHeader: View {
    let section: TodoStore.Section

    var body: some View {
        Text(section.rawValue)
            .font(.allo(13, weight: 700))
            .foregroundStyle(section == .overdue ? Color.nowLine : .muted)
            .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
            .padding(.horizontal, TodoList.side)
            .padding(.top, 14)
            .padding(.bottom, 2)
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
                    .font(.allo(13, weight: 700))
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
