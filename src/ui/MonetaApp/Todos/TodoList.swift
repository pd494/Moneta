import Moneta
import SwiftUI

struct TodoList: View {
    static let side: CGFloat = 16
    static let box: CGFloat = 20
    static let row: CGFloat = 50

    let panes: Panes
    let top: CGFloat
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            CategoryTabs(panes: panes)
            BlankTodo(typing: $typing, inline: !panes.isSplit, start: add)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(todoStore.shown, content: row)
                }
                .padding(.bottom, TabBar.clearance)
            }
            .scrollDisabled(todoStore.carried != nil)
            .scrollDismissesKeyboard(.interactively)
            .id(todoStore.category.id)
            .overlay {
                if todoStore.shown.isEmpty {
                    empty
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: todoStore.carried != nil) { _, carrying in carrying }
        .sensoryFeedback(.selection, trigger: todoStore.carried?.start)
        .hotReload()
    }

    @ViewBuilder private var empty: some View {
        switch todoStore.status {
        case .loading:
            EmptyView()
        case .loaded:
            Text(todoStore.category.list == nil ? "No to-dos yet." : "Hold a to-do and drop it on \(todoStore.category.name), or add one above.")
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .font(.row)
                .foregroundStyle(Color.muted)
        case .failed:
            VStack(spacing: 6) {
                Text("Couldn't load your to-dos.").foregroundStyle(Color.muted)
                Button("Try again") { Task { await todoStore.load() } }.foregroundStyle(Color.violet)
            }
            .font(.row)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("To-dos").foregroundStyle(Color.cardInk)
                Text(todoStore.open(in: .all), format: .number).foregroundStyle(Color.hint)
            }
            .font(.allo(24, weight: 700))
            Spacer()
            Button(action: add) {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                    Text("New to-do")
                }
                .font(.allo(14, weight: 600))
                .foregroundStyle(Color.violet)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Color.violet.opacity(0.1), in: .capsule)
                .padding(.vertical, 7)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
        }
        .frame(height: 44)
        .padding(.horizontal, Self.side)
        .padding(.vertical, 1)
        .padding(.top, panes.inset(.todos, top: top))
    }

    private func add() {
        panes.naming = false
        if panes.isSplit { panes.adding = true } else { typing = true }
    }

    private func row(_ todo: Todo) -> some View {
        let done = todoStore.isDone(todo)
        return HStack(spacing: 12) {
            box(done: done) { todoStore.toggle(todo) }
            Text(todo.title)
                .font(.allo(16, weight: 500))
                .foregroundStyle(Color.cardInk)
                .strikethrough(done)
                .opacity(done ? 0.45 : 1)
                .padding(.vertical, 12)
            Spacer(minLength: 8)
            detail(todo).lineLimit(1).fixedSize()
            if todoStore.category.id == Category.all.id, let category = todoStore.category(of: todo) {
                CategoryIcon(category: category, size: 13).foregroundStyle(category.tone.faint).frame(width: 18)
            }
        }
        .padding(.horizontal, Self.side)
        .frame(minHeight: Self.row)
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, Self.side + Self.box + 12) }
        .contentShape(.rect)
        .opacity(todoStore.carried?.todo.id == todo.id ? 0.25 : 1)
        .onTapGesture { todoStore.toggle(todo) }
        .gesture(LongPress(enabled: (panes.isSplit || !todoStore.lists.isEmpty) && !done && eventStore.opened == nil, inWindow: true) { state, point in carry(todo, state, to: point) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(todo.title)
        .accessibilityValue([done ? "Done" : nil, todoStore.category(of: todo)?.name, eventStore.drawn.blocks[todo.id].map { "Scheduled \(time($0))" }].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { todoStore.toggle(todo) }
    }

    private func box(done: Bool, toggle: @escaping () -> Void) -> some View {
        Checkbox(done: done, toggle: toggle)
            .scaleEffect(Self.box / Grid.mark)
            .frame(width: Self.box, height: Self.box)
    }

    @ViewBuilder private func detail(_ todo: Todo) -> some View {
        if let start = eventStore.drawn.blocks[todo.id] {
            Text(time(start))
                .font(.allo(13, weight: 600))
                .foregroundStyle(Color.violet)
        } else if let minutes = todo.estimateMinutes {
            Text(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
                .font(.allo(13, weight: 500))
                .foregroundStyle(Color.muted)
        }
    }

    private func time(_ start: Date) -> String {
        start.formatted(Calendar.current.isDateInToday(start) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
    }

    private func carry(_ todo: Todo, _ state: UIGestureRecognizer.State, to point: CGPoint) {
        switch state {
        case .began:
            eventStore.sketch = nil
            todoStore.finger = point
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { todoStore.carried = TodoStore.Carried(todo: todo, origin: point) }
        case .changed:
            let category = todoStore.category(at: point, for: todo)
            if category != todoStore.carried?.category { todoStore.carried?.category = category }
            todoStore.finger = point
        case .ended:
            drop()
        default:
            todoStore.carried = nil
            eventStore.sketch = nil
        }
    }

    private func drop() {
        guard let carried = todoStore.carried, let finger = todoStore.finger else { return }
        todoStore.carried = nil
        let todo = carried.todo
        let (place, frame): (TodoStore.Dropped.Place, CGRect)
        if let start = carried.start {
            let event = CalendarEvent(id: todo.id, title: todo.title, start: start, end: start + eventStore.length(of: todo), tone: eventStore.homeTone)
            (place, frame) = (.slot(event), carried.slot)
            eventStore.block(todo, at: start)
        } else if let category = carried.category {
            (place, frame) = (.category, todoStore.tabs[category] ?? .zero)
            todoStore.move(todo, to: category)
        } else {
            (place, frame) = (.home, CGRect(origin: carried.origin, size: .zero))
        }
        if !reduceMotion { todoStore.dropped = TodoStore.Dropped(todo: todo, finger: finger, place: place, frame: frame) }
    }
}
