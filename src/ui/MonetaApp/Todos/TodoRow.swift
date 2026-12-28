import Moneta
import SwiftUI

enum TodoLook: Int {
    case rows, blocks, next

    @MainActor static let design = Design("List", count: 3)
    @MainActor static var current: TodoLook { TodoLook(rawValue: design.pick) ?? .rows }
}

struct TodoRow: View {
    let todo: Todo
    var look = TodoLook.rows
    var leads = false
    let open: (Todo) -> Void

    var body: some View {
        let done = todoStore.isDone(todo)
        Group {
            switch look {
            case .rows: TodoLine(todo: todo).rowDivider()
            case .blocks: TodoTile(todo: todo)
            case .next: if leads { TodoLead(todo: todo) } else { TodoLine(todo: todo) }
            }
        }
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

private struct TodoLine: View {
    let todo: Todo
    var ink: Color?

    var body: some View {
        let done = todoStore.isDone(todo)
        HStack(spacing: 0) {
            TodoCheck(todo: todo, size: TodoList.box)
            VStack(alignment: .leading, spacing: 2) {
                Text(todo.title)
                    .font(.text(16, weight: 500))
                    .foregroundStyle(ink ?? .cardInk)
                    .strikethrough(done)
                TodoFacts(todo: todo, ink: ink)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(done ? 0.45 : 1)
            TodoTime(todo: todo, ink: ink).opacity(done ? 0.45 : 1).padding(.leading, 10)
            TodoCategory(todo: todo)
        }
        .padding(.trailing, TodoList.side)
        .frame(minHeight: TodoList.row)
        .fixedSize(horizontal: false, vertical: true)
        .hotReload()
    }
}

private struct TodoTile: View {
    private static let margin: CGFloat = 8
    private static let longest = 240
    private static let minute: CGFloat = 0.3

    let todo: Todo

    var body: some View {
        let tone = todoStore.category(of: todo)?.tone
        TodoLine(todo: todo, ink: tone?.ink)
            .padding(.horizontal, -Self.margin)
            .frame(minHeight: TodoList.row + CGFloat(min(todo.estimateMinutes ?? 0, Self.longest)) * Self.minute, alignment: .top)
            .background(tone?.block ?? .cardInk.opacity(0.05), in: .rect(cornerRadius: 13, style: .continuous))
            .opacity(todoStore.isDone(todo) ? 0.6 : 1)
            .padding(.horizontal, Self.margin)
            .padding(.vertical, 2)
            .hotReload()
    }
}

private struct TodoLead: View {
    private static let box: CGFloat = 26

    let todo: Todo

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            TodoCheck(todo: todo, size: Self.box).frame(height: 32)
            VStack(alignment: .leading, spacing: 6) {
                Text(todo.title)
                    .font(.text(25, weight: 700))
                    .foregroundStyle(Color.cardInk)
                    .lineLimit(3)
                HStack(spacing: 8) {
                    TodoTime(todo: todo)
                    TodoFacts(todo: todo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            TodoCategory(todo: todo, size: 20).frame(height: 32)
        }
        .padding(.trailing, TodoList.side)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .fixedSize(horizontal: false, vertical: true)
        .hotReload()
    }
}

private struct TodoCheck: View {
    let todo: Todo
    let size: CGFloat

    var body: some View {
        Checkbox(done: todoStore.isDone(todo), ring: todo.priority?.tone.faint) { todoStore.toggle(todo) }
            .scaleEffect(size / Grid.mark)
            .frame(width: size, height: size)
            .padding(.leading, TodoList.side)
            .padding(.trailing, TodoList.box + 12 - size)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .highPriorityGesture(TapGesture().onEnded { todoStore.toggle(todo) })
            .hotReload()
    }
}

private struct TodoCategory: View {
    let todo: Todo
    var size: CGFloat = 13

    var body: some View {
        if todoStore.category.id == Category.all.id, let category = todoStore.category(of: todo) {
            CategoryIcon(category: category, size: size).foregroundStyle(category.tone.faint).frame(width: size + 5).padding(.leading, 12)
        }
    }
}

private struct TodoTime: View {
    let todo: Todo
    var ink: Color?

    var body: some View {
        Group {
            if let block = eventStore.drawn.blocks[todo.id] {
                Text(short(block, timed: true) ?? "")
                    .foregroundStyle(ink ?? .violetInk)
                    .accessibilityLabel("On your calendar \(Due.name(block)), \(EventForm.clock(block))")
            } else if let due = todo.due, let text = short(due.start, timed: due.timed) {
                Text(text).foregroundStyle(ink ?? (todoStore.section(of: todo) == .overdue ? .nowLine : .muted))
            }
        }
        .font(.text(13, weight: 600))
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
    var ink: Color?

    var body: some View {
        let steps = todoStore.steps(of: todo)
        let done = steps.count(where: todoStore.isDone)
        if todo.estimateMinutes != nil || todo.repeat != nil || !steps.isEmpty {
            HStack(spacing: 8) {
                if let minutes = todo.estimateMinutes { Text(Todo.length(minutes)) }
                if !steps.isEmpty { Text("\(done)/\(steps.count)").accessibilityLabel("\(done) of \(steps.count) subtasks done") }
                if let cadence = todo.cadence.short {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.trianglehead.2.clockwise").font(.symbol(10, weight: .semibold)).accessibilityLabel("Repeats")
                        Text(cadence)
                    }
                }
            }
            .font(.text(13, weight: 500))
            .foregroundStyle(ink?.opacity(0.7) ?? .muted)
            .lineLimit(1)
        }
    }
}

struct TodoHeader: View {
    let section: TodoStore.Section

    var body: some View {
        Text(section.rawValue)
            .font(.text(13, weight: 700))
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
