import Moneta
import SwiftUI

struct TodoList: View {
    private static let side: CGFloat = 20
    private static let box: CGFloat = 20
    private static let row: CGFloat = 50
    private static let splitTop: CGFloat = 38

    let panes: Panes
    let top: CGFloat
    let search: () -> Void
    @State private var title = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if panes.adding { field }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(todoStore.todos, content: row)
                }
                .padding(.bottom, TabBar.clearance)
            }
            .scrollDisabled(todoStore.carried != nil)
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay {
            if todoStore.todos.isEmpty, !panes.adding {
                empty
            }
        }
        .onChange(of: panes.adding) { _, adding in
            if adding { focused = true } else { finish() }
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
            Text("No to-dos yet. Tap + to add one.")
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
        let split = panes.opened
        return HStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("To-dos").foregroundStyle(Color.cardInk)
                Text(todoStore.open, format: .number).foregroundStyle(Color.hint)
            }
            .font(.allo(24, weight: 700))
            Spacer()
            HeaderButtons(search: search)
                .opacity(1 - split)
                .allowsHitTesting(split == 0)
                .accessibilityHidden(split > 0)
        }
        .padding(.leading, 16)
        .padding(.trailing, 11)
        .padding(.vertical, 1)
        .padding(.top, top + (Self.splitTop - top) * split)
        .padding(.bottom, 6)
    }

    private var field: some View {
        HStack(spacing: 12) {
            box(done: false) {}
            TextField("New to-do", text: $title, axis: .vertical)
                .lineLimit(1...5)
                .font(.allo(16, weight: 500))
                .focused($focused)
                .submitLabel(.done)
                .onChange(of: title) { old, typed in
                    guard typed.contains(where: \.isNewline) else { return }
                    let key = typed.count == old.count + 1
                    title = typed.split(whereSeparator: \.isNewline).joined(separator: key ? "" : " ")
                    if key || typed.last?.isNewline == true { add() }
                }
                .padding(.vertical, 12)
            Button { panes.adding = false } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .padding(.trailing, -14)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, Self.side)
        .frame(minHeight: Self.row)
        .onAppear { focused = true }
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
        }
        .padding(.horizontal, Self.side)
        .frame(minHeight: Self.row)
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, Self.side + Self.box + 12) }
        .contentShape(.rect)
        .opacity(todoStore.carried?.todo.id == todo.id ? 0.25 : 1)
        .onTapGesture { todoStore.toggle(todo) }
        .gesture(LongPress(enabled: panes.isSplit && !done && eventStore.opened == nil, inWindow: true) { state, point in carry(todo, state, to: point) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(todo.title)
        .accessibilityValue([done ? "Done" : nil, eventStore.drawn.blocks[todo.id].map { "Scheduled \(time($0))" }].compactMap(\.self).joined(separator: ", "))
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

    private func add() {
        guard !title.isEmpty else { return panes.adding = false }
        todoStore.add(title)
        title = ""
    }

    private func finish() {
        focused = false
        title = ""
    }

    private func carry(_ todo: Todo, _ state: UIGestureRecognizer.State, to point: CGPoint) {
        switch state {
        case .began:
            eventStore.sketch = nil
            todoStore.carried = TodoStore.Carried(todo: todo)
            todoStore.finger = point
        case .changed:
            todoStore.finger = point
        case .ended:
            if let start = todoStore.carried?.start {
                eventStore.block(todo, at: start)
            }
            todoStore.carried = nil
        default:
            todoStore.carried = nil
            eventStore.sketch = nil
        }
    }
}

struct CarriedTodo: View {
    private static let width: CGFloat = 260

    var body: some View {
        GeometryReader { space in
            if let carried = todoStore.carried, let finger = todoStore.finger {
                HStack(spacing: 10) {
                    Checkbox(done: false) {}
                    Text(carried.todo.title).font(.allo(15, weight: 600)).foregroundStyle(Color.cardInk)
                    Spacer(minLength: 6)
                    if let start = carried.start {
                        Text(start.formatted(.dateTime.hour().minute()))
                            .font(.allo(13, weight: 600))
                            .foregroundStyle(Color.violet)
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(width: Self.width, height: 46)
                .background(.white, in: .rect(cornerRadius: 13, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .position(x: min(max(finger.x, Self.width / 2 + 12), space.size.width - Self.width / 2 - 12), y: finger.y - 44)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .hotReload()
    }
}
