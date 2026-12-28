import Moneta
import SwiftUI

struct TodoList: View {
    private static let adding = Design("New to-do", count: 2)
    static let side: CGFloat = 16
    static let box: CGFloat = 20
    static let row: CGFloat = 50
    static let typingHeight = Panes.headroom + splitHeader + CategoryTabs.row + 3 * row
    private static let header: CGFloat = 44
    private static let splitHeader: CGFloat = 32
    private static let title: CGFloat = 24
    private static let splitTitle: CGFloat = 17
    private static let flick: CGFloat = 0.2
    private static let flickSpeed: CGFloat = 400

    let panes: Panes
    let top: CGFloat
    @Binding var mode: CalendarMode
    @State private var previousMode: CalendarMode?
    @State private var width: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sections = todoStore.sections
        VStack(spacing: 0) {
            header
            CategoryTabs(panes: panes)
            BlankTodo(panes: panes)
                .frame(height: Self.adding.pick == 0 || panes.adding ? nil : 0, alignment: .top)
                .clipped()
                .accessibilityHidden(Self.adding.pick == 1 && !panes.adding)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sections, id: \.section) { group in
                        if sections.count > 1 || group.section != .undated { TodoHeader(section: group.section) }
                        ForEach(group.todos, content: row)
                    }
                    FinishedTodos(todos: todoStore.past, open: open)
                }
                .padding(.bottom, TabBar.clearance)
            }
            .scrollDisabled(todoStore.carried != nil)
            .scrollDismissesKeyboard(.interactively)
            .id(todoStore.category.id)
            .overlay {
                if sections.isEmpty, todoStore.past.isEmpty {
                    empty
                }
            }
            .gesture(Swipe(begins: { !panes.isSplit && panes.tab == .todos && todoStore.carried == nil }) { swipe($0, moved: $1, speed: $2) })
        }
        .animation(.easeOut(duration: 0.2), value: panes.adding)
        .offers(Self.adding, when: panes.shows(.todos))
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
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
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("To-dos").foregroundStyle(Color.cardInk)
            Text(todoStore.open(in: .all), format: .number).foregroundStyle(Color.hint)
        }
        .font(.allo(Self.title, weight: 700))
        .lineLimit(1)
        .scaleEffect(1 - (1 - Self.splitTitle / Self.title) * panes.opened, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.header - (Self.header - Self.splitHeader) * panes.opened)
        .overlay(alignment: .trailing) { if Self.adding.pick == 1 { plus } }
        .padding(.horizontal, Self.side)
        .padding(.vertical, 1 - panes.opened)
        .padding(.top, panes.inset(.todos, top: top))
    }

    private var plus: some View {
        Button { panes.adding = true } label: {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.violet)
                .frame(width: 30, height: 30)
                .background(Color.violet.opacity(0.1), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .padding(.trailing, -7)
        .accessibilityLabel("New to-do")
    }

    private func swipe(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        switch state {
        case .began:
            panes.begin()
            previousMode = previousMode ?? mode
            mode = .month
        case .changed:
            withTransaction(\.tracksVelocity, true) { panes.page = min(max(1 - moved / width, 0), 1) }
        case .ended:
            let flicked = panes.page == 1 && speed < -Self.flickSpeed
            land(on: flicked || panes.page - speed / width * Self.flick < 0.5 ? .calendar : .todos)
        default:
            land(on: .todos)
        }
    }

    private func land(on tab: Panes.Tab) {
        if tab == .calendar { previousMode = nil }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Panes.settle) { panes.page = tab.rawValue } completion: {
            guard panes.page == 1, let previousMode else { return }
            mode = previousMode
            self.previousMode = nil
        }
    }

    private func row(_ todo: Todo) -> some View {
        TodoRow(todo: todo, open: open)
            .gesture(LongPress(enabled: (panes.isSplit || !todoStore.lists.isEmpty) && !todoStore.isDone(todo) && eventStore.opened == nil && todoStore.opened == nil, inWindow: true) { state, point in
                carry(todo, state, to: point)
            })
    }

    private func open(_ todo: Todo) {
        panes.adding = false
        todoStore.opened = todo
    }

    private func carry(_ todo: Todo, _ state: UIGestureRecognizer.State, to point: CGPoint) {
        switch state {
        case .began:
            panes.adding = false
            eventStore.sketch = nil
            if todoStore.dropped != nil { (eventStore.lifted, todoStore.dropped) = (nil, nil) }
            todoStore.finger = point
            withAnimation(.easeOut(duration: 0.15)) { todoStore.carried = TodoStore.Carried(todo: todo, origin: point) }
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
        if let start = carried.start {
            let event = CalendarEvent(id: todo.id, title: todo.title, start: start, end: start + eventStore.length(of: todo), tone: eventStore.homeTone)
            eventStore.block(todo, at: start)
            if let landing = eventStore.sketch?.landing {
                todoStore.dropped = TodoStore.Dropped(id: carried.id, todo: todo, finger: finger, place: .slot(event), frame: carried.slot,
                                                      clip: carried.clip, monthly: carried.monthly, landing: landing)
                return
            }
        }
        let (place, frame): (TodoStore.Dropped.Place, CGRect)
        if let category = carried.category {
            (place, frame) = (.category, todoStore.tabs[category] ?? .zero)
            todoStore.move(todo, to: category)
        } else {
            (place, frame) = (.home, CGRect(origin: carried.origin, size: .zero))
        }
        if !reduceMotion { todoStore.dropped = TodoStore.Dropped(id: carried.id, todo: todo, finger: finger, place: place, frame: frame, landed: true) }
    }
}

private struct Swipe: UIGestureRecognizerRepresentable {
    let begins: () -> Bool
    let changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Sideways { Sideways(begins: begins) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.begins = begins
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        changed(recognizer.state, recognizer.translation(in: nil).x, recognizer.velocity(in: nil).x)
    }
}

private final class Sideways: NSObject, UIGestureRecognizerDelegate {
    var begins: () -> Bool

    init(begins: @escaping () -> Bool) {
        self.begins = begins
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: nil)
        return begins() && abs(velocity.x) > 1.5 * abs(velocity.y)
    }
}
