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
    private static let edge: CGFloat = 40
    private static let pause: CGFloat = 14
    private static let nudge: CGFloat = 12
    private static let scrollStep: CGFloat = 7

    let panes: Panes
    let top: CGFloat
    @Binding var mode: CalendarMode
    @State private var previousMode: CalendarMode?
    @State private var width: CGFloat = 1
    @State private var position = ScrollPosition(edge: .top)
    @State private var pace: CGFloat = 0
    @State private var keyboard = CGFloat.infinity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = todoStore.entries
        VStack(spacing: 0) {
            header
            CategoryTabs(panes: panes)
            BlankTodo(panes: panes)
                .frame(height: Self.adding.pick == 0 || panes.adding ? nil : 0, alignment: .top)
                .clipped()
                .accessibilityHidden(Self.adding.pick == 1 && !panes.adding)
            list(entries)
        }
        .animation(.easeOut(duration: 0.2), value: panes.adding)
        .offers(Self.adding, when: panes.shows(.todos))
        .offers(IssueLook.design, when: panes.shows(.todos) && waiting != nil)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
        .modifier(CarryHaptics())
        .onChange(of: todoStore.category.id) { position = ScrollPosition(edge: .top) }
        .task(id: pace) { await scrollAlong() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY ?? .infinity
        }
        .onChange(of: todoStore.added) { Task { await reveal() } }
        .hotReload()
    }

    private func list(_ entries: [TodoStore.Entry]) -> some View {
        ScrollView { rows(entries) }
            .scrollPosition($position)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { todoStore.layout.viewport = $0 }
            .scrollDisabled(todoStore.carried != nil || todoStore.sliding != nil)
            .scrollDismissesKeyboard(.interactively)
            .id(todoStore.category.id)
            .overlay {
                if entries.isEmpty, todoStore.past.isEmpty, waiting == nil {
                    empty
                }
            }
            .gesture(Swipe(begins: { !panes.isSplit && panes.tab == .todos && todoStore.carried == nil && todoStore.sliding == nil && !issueStore.strip.contains($0) }) { swipe($0, moved: $1, speed: $2) })
    }

    private func rows(_ entries: [TodoStore.Entry]) -> some View {
        let headed = todoStore.headed, provider = provider, issues = IssueLook.current
        return LazyVStack(spacing: 0) {
            if let provider, issues != .list { IssuePicker(provider: provider, look: issues) }
            ForEach(entries) { entry in
                Group {
                    if let todo = entry.todo { TodoRow(todo: todo, lined: !headed, open: open) } else if let category = entry.category {
                        TodoHeader(category: category, count: todoStore.open(in: category), first: entry.id == entries.first?.id)
                    }
                }
                .padding(.top, entry.spaced ? Self.pause : 0)
                .zIndex(todoStore.sliding?.id == entry.section ? 1 : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TodoStore.Layout.space)) } action: { todoStore.measured(entry.id, $0) }
            }
            if let provider, issues == .list { IssuePicker(provider: provider, look: issues) }
            FinishedTodos(todos: todoStore.past, first: entries.isEmpty || !headed, open: open)
        }
        .scrollTargetLayout()
        .coordinateSpace(.named(TodoStore.Layout.space))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { todoStore.layout.content = $0 }
        .gesture(LongPress(enabled: eventStore.opened == nil && todoStore.opened == nil, inWindow: true) { carry($0, to: $1) })
        .padding(.top, max(todoStore.sliding?.lead ?? 0, 0))
        .padding(.bottom, covered)
    }

    private var provider: AccountKind? { todoStore.category.provider.flatMap(AccountKind.init) }

    private var waiting: IssueStore.Status? {
        guard let status = provider.flatMap(issueStore.status) else { return nil }
        if case .loaded(let issues) = status, issues.isEmpty { return nil }
        return status
    }

    @ViewBuilder private var empty: some View {
        switch todoStore.status {
        case .loading:
            EmptyView()
        case .loaded:
            Text(hint)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .font(.row)
                .foregroundStyle(Color.muted)
        case .failed:
            VStack(spacing: 6) {
                Text("Couldn't load your to-dos.").foregroundStyle(Color.muted)
                Button("Try again") { Task { await todoStore.load() } }.foregroundStyle(Color.violetInk)
            }
            .font(.row)
        }
    }

    private var hint: String {
        let category = todoStore.category
        if category.id == Category.completed.id { return "Nothing completed yet." }
        if category.provider != nil { return "Nothing assigned to you in \(category.name)." }
        return category.list == nil ? "No to-dos yet." : "Hold a to-do and drop it on \(category.name), or add one above."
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
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                if todoStore.category.id == Category.all.id { grouping }
                if Self.adding.pick == 1 { plus }
            }
            .padding(.trailing, -7)
        }
        .padding(.horizontal, Self.side)
        .padding(.vertical, 1 - panes.opened)
        .padding(.top, panes.inset(.todos, top: top))
    }

    private var grouping: some View {
        PopupMenu(groups: { [[group("By category and date", byDate: true), group("By category only", byDate: false)]] }) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.symbol(14, weight: .semibold))
                .foregroundStyle(Color.hint)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Group to-dos")
        .accessibilityValue(todoStore.byDate ? "By category and date" : "By category only")
    }

    private func group(_ title: String, byDate: Bool) -> PopupChoice {
        PopupChoice(title: title, on: todoStore.byDate == byDate) { withAnimation(.snappy(duration: 0.3)) { todoStore.byDate = byDate } }
    }

    private var plus: some View {
        Button { panes.adding = true } label: {
            Image(systemName: "plus")
                .font(.symbol(14, weight: .bold))
                .foregroundStyle(Color.violetInk)
                .frame(width: 30, height: 30)
                .background(Color.violet.opacity(0.1), in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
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

    private func open(_ todo: Todo) {
        panes.adding = false
        todoStore.opened = todo
    }

    private func carry(_ state: UIGestureRecognizer.State, to point: CGPoint) {
        switch state {
        case .began:
            guard let todo = todoStore.todo(at: point) ?? issueStore.todo(at: point), !todoStore.isDone(todo) else { return lift(at: point) }
            panes.adding = false
            eventStore.sketch = nil
            if todoStore.dropped != nil { (eventStore.lifted, todoStore.dropped) = (nil, nil) }
            todoStore.finger = point
            withAnimation(.easeOut(duration: 0.15)) { todoStore.carried = TodoStore.Carried(todo: todo, origin: point) }
        case .changed:
            guard let carried = todoStore.carried else {
                pace = edgePace(at: point)
                return todoStore.slide(to: point.y, animation: quick)
            }
            let category = todoStore.category(at: point, for: carried.todo)
            if category != carried.category { todoStore.carried?.category = category }
            todoStore.finger = point
            pace = edgePace(at: point)
            aim()
        case .ended:
            pace = 0
            withAnimation(quick) { todoStore.endSlide(keep: true) }
            drop()
        default:
            pace = 0
            withAnimation(quick) { todoStore.endSlide(keep: false) }
            todoStore.carried = nil
            eventStore.sketch = nil
        }
    }

    private var quick: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    private func lift(at point: CGPoint) {
        withAnimation(quick) {
            guard todoStore.slide(from: point) else { return }
            panes.adding = false
            position.scrollTo(y: max(-(todoStore.sliding?.lead ?? 0), 0))
        }
    }

    private func aim() {
        guard let carried = todoStore.carried, let finger = todoStore.finger else { return }
        let spot = carried.category == nil ? todoStore.spot(at: finger, for: carried.todo) : nil
        guard spot != carried.spot else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { todoStore.carried?.spot = spot }
    }

    private func edgePace(at point: CGPoint) -> CGFloat {
        let viewport = todoStore.layout.viewport
        guard viewport.contains(point), let origin = todoStore.carried?.origin.y ?? todoStore.sliding?.origin else { return 0 }
        if point.y < min(viewport.minY + Self.edge, origin - Self.nudge) { return -1 }
        return point.y > max(viewport.maxY - TabBar.clearance, origin + Self.nudge) ? 1 : 0
    }

    private var covered: CGFloat {
        panes.adding ? max(todoStore.layout.viewport.maxY - keyboard, TabBar.clearance) : TabBar.clearance
    }

    private func reveal() async {
        guard let added = todoStore.added else { return }
        try? await Task.sleep(for: .milliseconds(50))
        if todoStore.layout.rows[added] == nil { position.scrollTo(id: added) }
        for _ in 0..<30 where todoStore.layout.rows[added] == nil { try? await Task.sleep(for: .milliseconds(16)) }
        let layout = todoStore.layout
        guard added == todoStore.added, let row = layout.rows[added], let frame = layout.frame(of: added) else { return }
        var clear = layout.viewport
        clear.size.height -= covered
        if clear.contains(frame) { return }
        let end = max(layout.content.height + covered - layout.viewport.height, 0)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { position.scrollTo(y: min(max(row.minY - Self.row, 0), end)) }
    }

    private func scrollAlong() async {
        while pace != 0, !Task.isCancelled {
            let layout = todoStore.layout
            let offset = layout.viewport.minY - layout.content.minY, end = max(layout.content.height + TabBar.clearance - layout.viewport.height, 0)
            let next = min(max(offset + pace * Self.scrollStep, 0), end)
            if next != offset {
                position.scrollTo(y: next)
                todoStore.sliding?.start -= next - offset
            }
            try? await Task.sleep(for: .milliseconds(16))
            if let held = todoStore.sliding { todoStore.slide(to: held.finger, animation: quick) } else { aim() }
        }
    }

    private func drop() {
        guard let carried = todoStore.carried, let finger = todoStore.finger else { return }
        todoStore.carried = nil
        let todo = carried.todo
        let placed = carried.start != nil || carried.category != nil || carried.spot != nil
        if placed, !todoStore.todos.contains(where: { $0.id == todo.id }) { todoStore.add(todo) }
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
            let row = todoStore.layout.frame(of: todo.id).map { CGRect(origin: $0.origin, size: CGSize(width: CarriedTodo.size.width, height: $0.height)) }
            (place, frame) = (.home, row ?? CGRect(origin: carried.origin, size: .zero))
            if let spot = carried.spot { todoStore.place(todo, at: spot) }
        }
        if !reduceMotion { todoStore.dropped = TodoStore.Dropped(id: carried.id, todo: todo, finger: finger, place: place, frame: frame, landed: true) }
    }
}

private struct CarryHaptics: ViewModifier {
    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.impact(weight: .medium), trigger: todoStore.carried != nil) { _, carrying in carrying }
            .sensoryFeedback(.impact(weight: .medium), trigger: todoStore.sliding?.id) { _, id in id != nil }
            .sensoryFeedback(.selection, trigger: todoStore.sliding?.slot) { old, new in old != nil && new != nil }
            .sensoryFeedback(.selection, trigger: todoStore.carried?.start)
            .sensoryFeedback(.selection, trigger: todoStore.carried?.spot) { _, _ in todoStore.carried != nil }
    }
}

struct Swipe: UIGestureRecognizerRepresentable {
    let begins: (CGPoint) -> Bool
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

final class Sideways: NSObject, UIGestureRecognizerDelegate {
    var begins: (CGPoint) -> Bool

    init(begins: @escaping (CGPoint) -> Bool) {
        self.begins = begins
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: nil)
        return begins(pan.location(in: nil)) && abs(velocity.x) > 1.5 * abs(velocity.y)
    }
}
