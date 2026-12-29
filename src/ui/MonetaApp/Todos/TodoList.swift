import Moneta
import SwiftUI

struct TodoList: View {
    static let side: CGFloat = 16
    static let box: CGFloat = 20
    static let row: CGFloat = 50
    static let typingHeight = Panes.headroom + CategoryTabs.row + 3 * row
    private static let header: CGFloat = 44
    private static let title: CGFloat = 24
    private static let plusSpace: CGFloat = 44 + side
    private static let edge: CGFloat = 40
    private static let nudge: CGFloat = 12
    private static let scrollStep: CGFloat = 7

    let panes: Panes
    let space: PaneSpace
    @Binding var mode: CalendarMode
    @State private var position = ScrollPosition(edge: .top)
    @State private var pace: CGFloat = 0
    @State private var keyboard = CGFloat.infinity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = todoStore.entries
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                CategoryTabs(panes: panes)
                plus
                    .padding(.trailing, Self.side)
                    .frame(width: Self.plusSpace * panes.opened, alignment: .trailing)
                    .opacity(panes.opened)
                    .allowsHitTesting(panes.opened > 0.5)
                    .accessibilityHidden(panes.opened <= 0.5)
            }
            .modifier(SplitPull(panes: panes, space: space, axis: .vertical, under: .todos))
            BlankTodo(panes: panes)
                .frame(height: panes.adding ? nil : 0, alignment: .top)
                .clipped()
                .accessibilityHidden(!panes.adding)
            list(entries)
                .modifier(CategorySwipe(panes: panes, page: preview))
                .modifier(PaneSwipe(panes: panes, from: .todos, mode: $mode) { todoStore.neighbor(-1) == nil && todoStore.sliding == nil && todoStore.slidOpen == nil && phoneReminders.held == nil })
        }
        .animation(.fade, value: panes.adding)
        .modifier(CarryHaptics())
        .onChange(of: todoStore.category.id) {
            position = ScrollPosition(edge: .top)
            todoStore.slidOpen = nil
        }
        .task(id: pace) { await scrollAlong() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboard = note.keyboardTop ?? .infinity
        }
        .onChange(of: todoStore.added) { Task { await reveal() } }
        .hotReload()
    }

    private func list(_ entries: [TodoStore.Entry]) -> some View {
        ScrollView { rows(entries, in: todoStore.category, live: true) }
            .scrollPosition($position)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { todoStore.layout.viewport = $0 }
            .scrollDisabled(todoStore.carried != nil || todoStore.sliding != nil || phoneReminders.held != nil)
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, phase in if phase == .interacting { todoStore.slidOpen = nil } }
            .id(todoStore.category.id)
            .overlay { placeholder(entries, in: todoStore.category) }
    }

    private func preview(_ category: Category) -> some View {
        let entries = todoStore.entries(of: todoStore.todos, in: category)
        return ScrollView { rows(entries, in: category, live: false) }
            .scrollDisabled(true)
            .overlay { placeholder(entries, in: category) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func placeholder(_ entries: [TodoStore.Entry], in category: Category) -> some View {
        if entries.isEmpty, category.id != Category.reminders.id || phoneReminders.items.isEmpty {
            empty(category)
        }
    }

    private func rows(_ entries: [TodoStore.Entry], in category: Category, live: Bool) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(entries) { entry in
                Group {
                    if let todo = entry.todo {
                        Group {
                            if entry.finished { FinishedTodo(todo: todo, open: open) } else { TodoRow(todo: todo, open: open) }
                        }
                        .modifier(SlideToDelete(id: entry.id, verb: "Delete") { todoStore.delete(todo) })
                    } else if let category = entry.category {
                        TodoHeader(category: category, count: entry.finished ? todoStore.past.count : todoStore.open(in: category), first: entry.id == entries.first?.id)
                    }
                }
                .zIndex(todoStore.sliding?.id == entry.section ? 1 : 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TodoStore.Layout.space)) } action: { if live { todoStore.measured(entry.id, $0) } }
            }
            if category.id == Category.reminders.id { ReminderRows(live: live, open: open) }
        }
        .scrollTargetLayout()
        .coordinateSpace(.named(TodoStore.Layout.space))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { content in
            guard live else { return }
            todoStore.layout.content = content
            todoStore.followSlide(animation: quick)
        }
        .gesture(LongPress(enabled: eventStore.opened == nil && todoStore.opened == nil, inWindow: true) { carry($0, to: $1) })
        .padding(.top, lead)
        .padding(.bottom, covered)
    }

    @ViewBuilder private func empty(_ category: Category) -> some View {
        switch todoStore.status {
        case .loading:
            EmptyView()
        case .loaded:
            Text(hint(category))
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

    private func hint(_ category: Category) -> String {
        if category.id == Category.completed.id { return "Nothing completed yet." }
        if category.id == Category.reminders.id { return phoneReminders.denied ? "Moneta can't see your reminders. Allow it in Settings." : "No open reminders." }
        return category.list == nil ? "No to-dos yet." : "Hold a to-do and drop it on \(category.name), or add one above."
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("To-dos").foregroundStyle(Color.cardInk)
            Text(todoStore.open(in: .all), format: .number).foregroundStyle(Color.muted)
        }
        .font(.allo(Self.title, weight: 700))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.header)
        .overlay(alignment: .trailing) {
            HStack(spacing: 0) {
                if todoStore.category.id == Category.all.id { grouping }
            }
        }
        .padding(.horizontal, Self.side)
        .padding(.vertical, 1)
        .modifier(Unfold(split: panes.split, sheet: panes.tab != .todos, height: Self.header + 2))
        .allowsHitTesting(panes.opened < 0.5)
        .accessibilityHidden(panes.opened >= 0.5)
        .padding(.top, panes.inset(.todos, in: space))
    }

    private var grouping: some View {
        PopupMenu(groups: { [[group("By category and date", byDate: true), group("By category only", byDate: false)]] }) { groupingMark }
        .accessibilityLabel("Group to-dos")
        .accessibilityValue(todoStore.byDate ? "By category and date" : "By category only")
    }

    private var groupingMark: some View {
        Image(systemName: "line.3.horizontal.decrease")
            .font(.symbol(14, weight: .semibold))
            .foregroundStyle(Color.soft)
            .frame(width: 44, height: 44, alignment: .trailing)
            .contentShape(.rect)
    }

    private func group(_ title: String, byDate: Bool) -> PopupChoice {
        PopupChoice(title: title, on: todoStore.byDate == byDate) { withAnimation(.change) { todoStore.byDate = byDate } }
    }

    private var plus: some View {
        Button { panes.adding = true } label: {
            Image(systemName: "plus")
                .font(.symbol(16, weight: .bold))
                .foregroundStyle(Color.violetInk)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New to-do")
    }

    private func open(_ todo: Todo) {
        panes.adding = false
        todoStore.open(todo)
    }

    private func carry(_ state: UIGestureRecognizer.State, to point: CGPoint) {
        if state == .began { todoStore.slidOpen = nil }
        if todoStore.category.id == Category.reminders.id { return phoneReminders.drag(state, to: point) }
        switch state {
        case .began:
            guard let todo = todoStore.todo(at: point), !todoStore.isDone(todo) else { return lift(at: point) }
            panes.adding = false
            eventStore.sketch = nil
            if todoStore.dropped != nil { (eventStore.lifted, todoStore.dropped) = (nil, nil) }
            todoStore.finger = point
            withAnimation(.fade) { todoStore.carried = TodoStore.Carried(todo: todo, origin: point) }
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

    private var quick: Animation? { reduceMotion ? nil : .change }

    private func lift(at point: CGPoint) {
        var held: String?
        withAnimation(quick ?? .linear(duration: 0)) {
            guard todoStore.slide(from: point) else { return }
            held = todoStore.sliding?.id
            position.scrollTo(y: max(-(todoStore.sliding?.lead ?? 0), 0))
        } completion: {
            todoStore.settleSlide(held, animation: quick)
        }
    }

    private func aim() {
        guard let carried = todoStore.carried, let finger = todoStore.finger else { return }
        let spot = carried.category == nil ? todoStore.spot(at: finger, for: carried) : nil
        guard spot != carried.spot else { return }
        withAnimation(reduceMotion ? nil : .change) { todoStore.carried?.spot = spot }
    }

    private func edgePace(at point: CGPoint) -> CGFloat {
        let viewport = todoStore.layout.viewport
        guard viewport.contains(point), let origin = todoStore.carried?.origin.y ?? todoStore.sliding?.origin else { return 0 }
        if point.y < min(viewport.minY + Self.edge, origin - Self.nudge) { return -1 }
        return point.y > max(viewport.maxY - covered, origin + Self.nudge) ? 1 : 0
    }

    private var lead: CGFloat { max(todoStore.sliding?.lead ?? 0, 0) }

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
        withAnimation(reduceMotion ? nil : .change) { position.scrollTo(y: min(max(row.minY - Self.row, 0), end)) }
    }

    private func scrollAlong() async {
        while pace != 0, !Task.isCancelled {
            let layout = todoStore.layout
            let offset = layout.viewport.minY - layout.content.minY + lead, end = max(lead + layout.content.height + covered - layout.viewport.height, 0)
            let next = min(max(offset + pace * Self.scrollStep, 0), end)
            if next != offset, todoStore.sliding?.settled != false { position.scrollTo(y: next) }
            try? await Task.sleep(for: .milliseconds(16))
            if todoStore.sliding == nil { aim() }
        }
    }

    private func drop() {
        guard let carried = todoStore.carried, let finger = todoStore.finger else { return }
        todoStore.carried = nil
        let todo = carried.todo
        let placed = carried.start != nil || carried.category != nil || carried.spot != nil
        if let start = carried.start {
            let event = CalendarEvent(id: todo.id, title: todo.title, start: start, end: start + eventStore.length(of: todo), tone: eventStore.homeTone, todoID: todo.id)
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
            .sensoryFeedback(.impact(weight: .medium), trigger: phoneReminders.held?.id) { _, id in id != nil }
            .sensoryFeedback(.selection, trigger: todoStore.carried?.spot) { _, _ in todoStore.carried != nil }
    }
}

private struct Unfold: ViewModifier, Animatable {
    var split: CGFloat
    let sheet: Bool
    let height: CGFloat

    nonisolated var animatableData: CGFloat {
        get { split }
        set { split = newValue }
    }

    func body(content: Content) -> some View {
        let shown = 1 - Panes.opened(split)
        content
            .frame(height: height * shown, alignment: .bottom)
            .clipped()
            .opacity(sheet && split > 0 ? 0 : shown)
    }
}
