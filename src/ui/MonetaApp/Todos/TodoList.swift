import Moneta
import SwiftUI

struct TodoList: View {
    static let side: CGFloat = 16
    static let box: CGFloat = 20
    static let row: CGFloat = 50
    static let typingHeight = Panes.underBar + splitHeader + MiniDay.height + 2 * row
    private static let header: CGFloat = 44
    private static let splitHeader: CGFloat = 32
    private static let title: CGFloat = 24
    private static let splitTitle: CGFloat = 17
    private static let flick: CGFloat = 0.2
    private static let flickSpeed: CGFloat = 400

    let panes: Panes
    let top: CGFloat
    @Binding var mode: CalendarMode
    @State private var timing: String?
    @State private var previousMode: CalendarMode?
    @State private var width: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            Collapse(amount: panes.opened) { CategoryTabs(panes: panes) }
                .clipped()
                .opacity(1 - panes.opened)
                .allowsHitTesting(panes.opened < 0.5)
                .accessibilityHidden(panes.opened > 0.5)
            BlankTodo(panes: panes)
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
            .gesture(Swipe(begins: { !panes.isSplit && panes.tab == .todos && timing == nil && todoStore.carried == nil }) { swipe($0, moved: $1, speed: $2) })
        }
        .animation(.easeOut(duration: 0.2), value: panes.adding)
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
            Text(todoStore.category.list == nil || panes.isSplit ? "No to-dos yet." : "Hold a to-do and drop it on \(todoStore.category.name), or add one above.")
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
        let split = panes.opened > 0.5
        let category = split ? todoStore.category : .all
        let title = category.id == Category.all.id ? "To-dos" : category.name
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).foregroundStyle(Color.cardInk)
            Text(todoStore.open(in: category), format: .number).foregroundStyle(Color.hint)
        }
        .font(.allo(Self.title, weight: 700))
        .lineLimit(1)
        .contentTransition(.opacity)
        .animation(.easeOut(duration: 0.15), value: title)
        .scaleEffect(1 - (1 - Self.splitTitle / Self.title) * panes.opened, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.header - (Self.header - Self.splitHeader) * panes.opened)
        .padding(.horizontal, Self.side)
        .padding(.vertical, 1 - panes.opened)
        .padding(.top, panes.inset(.todos, top: top))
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
        VStack(spacing: 0) {
            line(todo)
            if timing == todo.id {
                MiniDay(title: todo.title, length: eventStore.length(of: todo), placed: eventStore.drawn.blocks[todo.id], todo: todo.id) { place(todo, at: $0) }
                    .transition(.opacity)
            }
        }
        .clipped()
        .overlay(alignment: .bottom) { Color.gridLine.frame(height: 1).padding(.leading, Self.side + Self.box + 12) }
    }

    private func toggleTimes(_ todo: Todo) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { timing = timing == todo.id ? nil : todo.id }
    }

    private func place(_ todo: Todo, at start: Date) {
        eventStore.block(todo, at: start)
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if timing == todo.id, eventStore.drawn.blocks[todo.id] == start { toggleTimes(todo) }
        }
    }

    private func line(_ todo: Todo) -> some View {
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
            if !done { TimeButton(open: timing == todo.id) { toggleTimes(todo) } }
        }
        .padding(.horizontal, Self.side)
        .frame(minHeight: Self.row)
        .contentShape(.rect)
        .opacity(todoStore.carried?.todo.id == todo.id ? 0.25 : 1)
        .onTapGesture { todoStore.toggle(todo) }
        .gesture(LongPress(enabled: (panes.isSplit || !todoStore.lists.isEmpty) && !done && eventStore.opened == nil, inWindow: true) { state, point in carry(todo, state, to: point) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(todo.title)
        .accessibilityValue([done ? "Done" : nil, todoStore.category(of: todo)?.name, eventStore.drawn.blocks[todo.id].map { "Scheduled \(time($0))" }].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { todoStore.toggle(todo) }
        .accessibilityAction(named: "Pick a time") { toggleTimes(todo) }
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
            panes.adding = false
            eventStore.sketch = nil
            if todoStore.dropped != nil { (eventStore.lifted, todoStore.dropped) = (nil, nil) }
            todoStore.finger = point
            withAnimation(.easeOut(duration: 0.15)) { todoStore.carried = TodoStore.Carried(todo: todo, origin: point) }
        case .changed:
            let category = panes.isSplit ? nil : todoStore.category(at: point, for: todo)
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

private struct Collapse: Layout {
    var amount: CGFloat

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * (1 - amount))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
