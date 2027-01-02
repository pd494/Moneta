import Moneta
import SwiftUI
import os

@MainActor let todoStore = TodoStore()

extension Todo {
    var blockLength: TimeInterval { TimeInterval(blockMinutes * 60) }
}

@MainActor @Observable final class TodoStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "todos")
    private static let looksKey = "categoryLooks"
    private static let byDateKey = "todosByDate"
    nonisolated private static let orderKey = "categoryOrder"
    private static let foldedKey = "foldedCategories"
    private static let rolling = Duration.milliseconds(300)
    private static let holding = Duration.seconds(6)
    private static let filling = Duration.milliseconds(50)

    struct Carried {
        let id = UUID()
        let todo: Todo
        let origin: CGPoint
        var start: Date?
        var slot = CGRect.zero
        var clip: CGRect?
        var monthly = false
        var category: String?
        var spot: Spot?
    }

    struct Dropped {
        enum Place {
            case slot(CalendarEvent), category, home
        }

        let id: UUID
        let todo: Todo
        let finger: CGPoint
        var place: Place
        var frame: CGRect
        var clip: CGRect?
        var monthly = false
        var compact = true
        var landing: Int?
        var landed = false
        var covers = false

        @MainActor var drawn: CalendarEvent? {
            guard case .slot(let event) = place else { return nil }
            return eventStore.events(on: event.start).first { $0.start == event.start && eventStore.event($0)?.todo == todo.id }
        }

        @MainActor func ready(at version: Int) -> Bool {
            guard !landed, let landing else { return false }
            return version >= landing
        }
    }

    struct Deletion {
        let todo: Todo
        let family: Set<String>
        let before: [Todo]
    }

    struct Undoable: Hashable {
        let todo: String
        let count: Int
        let text: String
    }

    enum Status {
        case loading, loaded, failed
    }

    var opened: Todo? { didSet { if opened == nil { draft = nil } } }
    private(set) var draft: TodoForm?
    var todos: [Todo] = [] {
        didSet {
            revision += 1
            guard let carried, !todos.contains(where: { $0.id == carried.todo.id }) else { return }
            self.carried = nil
            eventStore.sketch = nil
        }
    }
    private(set) var revision = 0
    var blockChanges = BlockChanges()
    var carried: Carried? { didSet { if carried == nil { (finger, aimed) = (nil, nil) } } }
    @ObservationIgnored var aimed: Aim?
    var finger: CGPoint?
    var dropped: Dropped?
    var selected = Category.all.id
    var byDate: Bool {
        get { groupsByDate }
        set {
            let old = groupsByDate
            groupsByDate = newValue
            saveSetting(Self.byDateKey, newValue ? "true" : "false") { [self] in groupsByDate = old }
        }
    }
    private var groupsByDate = UserDefaults.standard.object(forKey: TodoStore.byDateKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(groupsByDate, forKey: Self.byDateKey) }
    }
    var folded = Set(UserDefaults.standard.stringArray(forKey: TodoStore.foldedKey) ?? [Category.completed.id]) {
        didSet { UserDefaults.standard.set(Array(folded), forKey: Self.foldedKey) }
    }
    var sliding: Slide?
    private(set) var added: String?
    private(set) var finishes = 0
    private(set) var leaving: Set<String> = []
    var slidOpen: String?
    private var undos = 0
    private var held: Deletion?
    private var shifted: (todo: String, from: [Todo])?
    var undoable: Undoable? {
        didSet { if undoable == nil { sendHeld() } }
    }
    @ObservationIgnored var tabs: [String: CGRect] = [:]
    @ObservationIgnored var layout = Layout()
    private(set) var lists = [Category.inbox]
    private var placed = UserDefaults.standard.stringArray(forKey: TodoStore.orderKey) ?? [] {
        didSet { UserDefaults.standard.set(placed, forKey: Self.orderKey) }
    }
    private var looks: [String: Category.Look] = UserDefaults.standard.data(forKey: TodoStore.looksKey).flatMap { try? JSONDecoder().decode([String: Category.Look].self, from: $0) } ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(looks), forKey: Self.looksKey) }
    }
    private var finished: [String: Bool] = [:]
    private(set) var checked: [String: Bool] = [:]
    @ObservationIgnored private var rolled: [String: (from: Todo, blocks: [String], turn: Event?)] = [:]
    private(set) var hasUnsent = false
    @ObservationIgnored private var unshared: [String] = []
    @ObservationIgnored private var unsharedSettings: [String: String] = [:]
    @ObservationIgnored private var sharedSettings: Set<String> = []
    @ObservationIgnored private var styled: Set<String> = []
    @ObservationIgnored private var toggles: [String: Int] = [:]
    private(set) var status = Status.loading
    @ObservationIgnored private var saving = 0
    @ObservationIgnored private var changes = 0
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var showing: Task<Void, Never>?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var outdated = true
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored var reading: Task<Void, Never>?

    var categories: [Category] {
        let usual = [.all] + lists + [.completed]
        let named = Dictionary(usual.map { ($0.id, $0) }) { first, _ in first }
        return CategoryOrder.arrange(usual.map(\.id), lists: sharedLists, like: placed).compactMap { named[$0] }
    }

    private var sharedLists: [String] { lists.map(\.id).filter { $0 != Todo.reminders } }

    var stacked: [Category] { categories.filter { $0.id != Category.all.id } }

    var category: Category { selected == Category.all.id ? .all : categories.first { $0.id == selected } ?? .all }

    func neighbor(_ step: Int) -> Category? {
        let all = categories
        guard let index = all.firstIndex(where: { $0.id == category.id }), all.indices.contains(index + step) else { return nil }
        return all[index + step]
    }

    func open(in category: Category) -> Int { todos.count { $0.parentId == nil && !isDone($0) && category.holds($0) } }

    var openTodos: [Todo] {
        let ids = Set(todos.map(\.id))
        return todos.filter { !isDone($0) && $0.parentId.map(ids.contains) != true }
    }

    var inbox: Category { lists.first { $0.id == Todo.inbox } ?? .inbox }

    func category(of todo: Todo) -> Category {
        lists.first { $0.holds(todo) } ?? inbox
    }

    func category(of todo: Todo, in list: String) -> Category {
        var moved = todo
        moved.move(to: list)
        return category(of: moved)
    }

    func category(at point: CGPoint, for todo: Todo) -> String? {
        categories.first { category in
            category.list.map { $0 != todo.listId && accepts(todo, in: $0) } == true && tabs[category.id]?.contains(point) == true
        }?.id
    }

    var nextLook: Category.Look { Self.look(at: lists.count) }

    func look(of category: Category) -> Category.Look { looks[category.id] ?? Self.look(for: category.id, at: lists.count) }

    private static func look(at index: Int) -> Category.Look { Category.Look(tone: Category.tones[index % Category.tones.count].hex) }

    private static func look(for id: String, at index: Int) -> Category.Look {
        switch id {
        case Todo.inbox: Category.plain
        case Todo.reminders: Category.reminderLook
        default: look(at: index)
        }
    }

    func home(_ category: Category) -> String { category.list ?? Todo.inbox }

    func hover(from start: Date, to end: Date) {
        guard let title = carried?.todo.title else { return }
        carried?.start = start
        eventStore.sketch = EventStore.Sketch(start: start, end: end, allDay: false, tone: eventStore.homeTone, title: title)
    }

    func unhover() {
        guard carried?.start != nil else { return }
        carried?.start = nil
        eventStore.sketch = nil
    }

    var finishedCount: Int { todos.count(where: isDone) }

    func isDone(_ todo: Todo) -> Bool { finished[todo.id] ?? (todo.completedAt != nil) }

    func load() async {
        #if DEBUG
        if EventStore.launchFixture != nil {
            if status != .loaded { (lists, todos, status) = (TodoFixture.chosen.lists, TodoFixture.chosen.todos, .loaded) }
            if phoneReminders.on != lists.contains(where: { $0.id == Todo.reminders }) {
                lists = lists.filter { $0.id != Todo.reminders } + reminders
                todos = todos.filter { $0.listId != Todo.reminders } + (phoneReminders.on ? TodoFixture.reminders : [])
            }
            return
        }
        #endif
        if demoMode.on {
            if status != .loaded { (lists, todos, status) = (DemoData.lists, DemoData.todos, .loaded) }
            return
        }
        guard saving == 0, syncing == nil else { return stale = true }
        let started = session
        let task = Task {
            repeat {
                stale = false
                await sync()
            } while stale && saving == 0
            if session == started { syncing = nil }
        }
        syncing = task
        await task.value
    }

    func readSaved() async {
        guard status != .loaded else { return }
        await showSaved()
        if status != .loaded { await load() }
    }

    func showSaved() async {
        guard status != .loaded, EventStore.fixture == nil else { return }
        let started = session
        let task = showing ?? Task {
            do {
                if try await moneta.todos.saved { try await show() }
            } catch {
                Self.log.error("Reading the saved to-dos failed: \(error.localizedDescription)")
            }
            if session == started { showing = nil }
        }
        showing = task
        await task.value
    }

    private func sync() async {
        if status == .failed { status = .loading }
        let started = session
        do {
            if status == .loading { await showSaved() }
            do {
                if try await phoneReminders.sync() { outdated = true }
            } catch {
                Self.log.error("Syncing reminders failed: \(error.localizedDescription)")
            }
            guard session == started else { return }
            if outdated, status == .loaded { try await show() }
            let synced = try await moneta.todos.sync()
            guard session == started else { return }
            for error in synced.refused { Self.log.error("A to-do change was refused: \(error.localizedDescription)") }
            if !synced.refused.isEmpty {
                eventStore.failure = "Couldn't save a to-do change."
                blockChanges.undo(synced.refusedBlocks)
            }
            if synced.changed { outdated = true }
            if outdated { try await show() }
            if !outdated {
                shareLooks()
                shareSettings()
            }
        } catch {
            if session == started, status == .loading, !Task.isCancelled { status = .failed }
            Self.log.error("Syncing to-dos failed: \(error.localizedDescription)")
        }
    }

    private func show() async throws {
        let started = session, before = changes
        let loaded = try await moneta.todos.everything()
        let settings = try await moneta.todos.settings()
        let waiting = try await moneta.todos.waitingBlocks
        guard session == started else { return }
        guard changes == before, saving == 0 else { return outdated = true }
        lists = loaded.lists.enumerated().map { index, list in
            let look = list.look ?? looks[list.id] ?? Self.look(for: list.id, at: index)
            if looks[list.id] != look { looks[list.id] = look }
            return .list(id: list.id, name: list.name, look: look)
        } + reminders
        if let byDate = settings[Self.byDateKey] { groupsByDate = byDate == "true" }
        if let order = settings[Self.orderKey] { placed = order.split(separator: ",").map(String.init) }
        preferences.follow(settings)
        liveDesign.follow(settings)
        eventStore.follow(settings)
        healthStore.follow(settings)
        var mine = preferences.settings.merging(eventStore.settings) { $1 }.merging(healthStore.settings) { $1 }
        if !groupsByDate { mine[Self.byDateKey] = "false" }
        if !placed.isEmpty { mine[Self.orderKey] = placed.joined(separator: ",") }
        unsharedSettings = mine.filter { settings[$0.key] == nil }
        blockChanges.add(waiting)
        todos = loaded.todos.reversed().filter { $0.listId != Todo.reminders || phoneReminders.shown }
        finished = [:]
        outdated = false
        status = .loaded
        unshared = loaded.lists.filter { $0.look == nil && looks[$0.id] != Category.plain }.map(\.id)
    }

    private var reminders: [Category] {
        phoneReminders.shown ? [.list(id: Todo.reminders, name: "Apple Reminders", look: looks[Todo.reminders] ?? Category.reminderLook)] : []
    }

    func reread() async {
        outdated = true
        await load()
    }

    private func shareLooks() {
        for id in unshared where styled.insert(id).inserted {
            if let look = looks[id] { sendLook(look, of: id, replacing: look) }
        }
        unshared = []
    }

    private func shareSettings() {
        for (id, value) in unsharedSettings where sharedSettings.insert(id).inserted { saveSetting(id, value) {} }
        unsharedSettings = [:]
    }

    func saveSetting(_ id: String, _ value: String, undo: @escaping @MainActor () -> Void) {
        unsharedSettings[id] = nil
        save(failure: "Couldn't save the setting.") {
            try await moneta.todos.saveSetting(id, value)
        } undo: { undo() }
    }

    private func sendLook(_ look: Category.Look, of id: String, replacing old: Category.Look) {
        save(failure: "Couldn't save the category.") {
            try await moneta.todos.styleList(id, as: look)
        } undo: { [self] in
            show(old, for: id)
        }
    }

    private func show(_ look: Category.Look, for id: String) {
        guard let index = lists.firstIndex(where: { $0.id == id }) else { return }
        looks[id] = look
        lists[index] = .list(id: id, name: lists[index].name, look: look)
    }

    func finishSending(within limit: Duration) async {
        undoable = nil
        guard EventStore.fixture == nil else { return }
        await work(atMost: limit) { [self] in
            await last?.value
            await load()
            await syncing?.value
        }
        hasUnsent = (try? await moneta.todos.hasUnsent) ?? false
    }

    func compose(_ todo: Todo, as form: TodoForm? = nil) {
        guard opened == nil else { return }
        draft = form ?? TodoForm(todo, steps: [])
        opened = todo
    }

    func add(_ todo: Todo, planned: Bool = true, reminders: [Int]? = nil) {
        undoable = nil
        if category.list == nil { selected = Category.all.id }
        withAnimation(.change) {
            folded.remove(category(of: todo).id)
            todos.insert(todo, at: 0)
        }
        if todo.parentId == nil { added = todo.id }
        let waits = todo.listId == Todo.reminders
        if planned, !waits { eventStore.plan(todo, reminders: reminders) }
        save(failure: "Couldn't add the to-do.") {
            try await moneta.todos.add(todo)
        } saved: { [self] saved in
            if saved.id != todo.id { outdated = true }
            if planned, waits { eventStore.plan(saved, reminders: reminders) }
        } undo: { [self] in
            todos.removeAll { $0.id == todo.id }
            eventStore.unplan(todo)
        }
    }

    func toggle(_ todo: Todo) {
        let done = !isDone(todo)
        toggles[todo.id, default: 0] += 1
        let toggle = toggles[todo.id]
        if done {
            finished[todo.id] = true
            finishes += 1
            leaving.insert(todo.id)
        } else {
            withAnimation(.change) {
                finished[todo.id] = false
                leaving.remove(todo.id)
            }
        }
        let before = rolled.removeValue(forKey: todo.id)
        let blocks = todo.repeat == nil ? [] : done ? eventStore.openBlocks(of: todo).map(\.id) : before?.blocks ?? []
        let turn = todo.repeat == nil ? nil : done ? eventStore.turn(of: todo) : before?.turn
        for block in blocks { checked[block] = done }
        if let turn { eventStore.mark(turn, done: done) }
        if done, let next = try? todo.repeat?.next(after: todo.due, in: .current) {
            rolled[todo.id] = (todo, blocks, turn)
            roll(todo, to: next, after: toggle)
        } else if done {
            leave(todo.id, after: toggle)
        }
        save(failure: "Couldn't save the to-do.") {
            if done {
                return try await moneta.todos.complete(todo.id, in: .current)
            } else {
                return try await moneta.todos.reopen(todo, blocks: blocks)
            }
        } saved: { [self] saved in
            guard done == (saved.completedAt != nil), let index = todos.firstIndex(where: { $0.id == saved.id }) else { return }
            todos[index] = saved
        } undo: { [self] in
            guard toggles[todo.id] == toggle else { return }
            finished[todo.id] = nil
            for block in blocks { checked[block] = !done }
            if let turn { eventStore.mark(turn, done: !done) }
            rolled[todo.id] = done ? nil : before
            if todo.repeat != nil, let index = todos.firstIndex(where: { $0.id == todo.id }) { todos[index].due = todo.due }
        }
    }

    func finish(_ id: String) async -> Bool {
        if EventStore.fixture != nil { await load() }
        if status == .loaded, let todo = todos.first(where: { $0.id == id }) {
            if !isDone(todo) { toggle(todo) }
            await last?.value
            return todos.first { $0.id == id }.map(isDone) ?? true
        }
        saving += 1
        changes += 1
        outdated = true
        let started = session
        let saved: Bool
        do {
            try await moneta.todos.complete(id, in: .current)
            saved = true
        } catch {
            Self.log.error("Completing a to-do failed: \(error.localizedDescription)")
            saved = false
        }
        guard session == started else { return saved }
        saving -= 1
        if saving == 0 { Task { await load() } }
        return saved
    }

    func todo(_ id: String?) -> Todo? { todos.first { $0.id == id } }

    func open(_ todo: Todo) {
        draft = nil
        guard let block = eventStore.block(of: todo) else { return opened = todo }
        eventStore.open(block, as: CalendarEvent(block, in: eventStore.drawn.zone))
    }

    func isDone(_ event: Event) -> Bool {
        guard let todo = self.todo(event.todo) else { return false }
        return todo.repeat == nil ? isDone(todo) : checked[event.id] ?? event.done
    }

    func check(_ row: CalendarEvent) {
        if let todo = row.todo, todo.repeat == nil { return toggle(todo) }
        if let event = eventStore.event(row) { check(event) }
    }

    func check(_ event: Event) {
        guard let index = todos.firstIndex(where: { $0.id == event.todo }) else { return }
        let todo = todos[index]
        guard todo.repeat != nil else { return toggle(todo) }
        let done = isDone(event)
        if done, let rolled = rolled[todo.id], rolled.blocks.contains(event.id) || rolled.turn?.id == event.id {
            return uncheck(rolled.from, at: index)
        }
        if !done, !event.inSeries || eventStore.turn(of: todo)?.id == event.id { return toggle(todo) }
        checked[event.id] = nil
        eventStore.mark(event, done: !done)
    }

    func settle(_ events: [Event]) {
        if !blockChanges.titles.isEmpty { blockChanges.settle(events) }
        guard !checked.isEmpty else { return }
        for event in events where checked[event.id] == event.done { checked[event.id] = nil }
    }

    func checkOff(_ todo: Todo) {
        toggle(todo)
        undoable = nil
        if isDone(todo) { offerUndo(of: todo, "To-do done") }
    }

    func hold(_ deletion: Deletion) {
        undoable = nil
        leaving.subtract(deletion.family)
        if deletion.todo.repeat != nil { for id in deletion.family { finished[id] = nil } }
        saving += 1
        changes += 1
        held = deletion
        offerUndo(of: deletion.todo, "To-do deleted")
        let undo = undoable
        Task {
            try? await Task.sleep(for: Self.holding)
            if undoable == undo { undoable = nil }
        }
    }

    func offerUndo(of todo: Todo, _ text: String, from before: [Todo]? = nil) {
        shifted = before.map { (todo.id, $0) }
        eventStore.undoable = nil
        undos += 1
        undoable = Undoable(todo: todo.id, count: undos, text: text)
    }

    private func sendHeld() {
        guard let deletion = held else { return }
        held = nil
        saving -= 1
        send(deletion)
    }

    func undo() {
        guard let id = undoable?.todo else { return }
        if let deletion = held {
            held = nil
            undoable = nil
            undoDeletion(deletion)
            saving -= 1
            if saving == 0 { Task { await load() } }
            return
        }
        undoable = nil
        if let shifted, shifted.todo == id { return putBack(id, from: shifted.from) }
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
        if let rolled = rolled[id] {
            uncheck(rolled.from, at: index)
        } else if isDone(todos[index]) {
            toggle(todos[index])
        }
    }

    private func putBack(_ id: String, from before: [Todo]) {
        shifted = nil
        guard let place = before.firstIndex(where: { $0.id == id }), todos.contains(where: { $0.id == id }) else { return }
        var restored = todos.filter { $0.id != id }
        restored.insert(before[place], at: min(place, restored.count))
        withAnimation(.change) { keep(restored, moving: id) }
    }

    private func uncheck(_ todo: Todo, at index: Int) {
        finished[todo.id] = true
        todos[index].due = todo.due
        toggle(todo)
    }

    private func leave(_ id: String, after toggle: Int?) {
        Task {
            try? await Task.sleep(for: Self.filling)
            guard toggles[id] == toggle else { return }
            withAnimation(.press) { _ = leaving.remove(id) }
        }
    }

    private func roll(_ todo: Todo, to due: Due, after toggle: Int?) {
        Task {
            try? await Task.sleep(for: Self.rolling)
            guard toggles[todo.id] == toggle, finished[todo.id] == true, let index = todos.firstIndex(where: { $0.id == todo.id }) else { return }
            withAnimation(.change) {
                leaving.remove(todo.id)
                todos[index].due = due
                for id in [todo.id] + steps(of: todo).map(\.id) { finished[id] = false }
            }
        }
    }

    func move(_ todo: Todo, to id: String) {
        guard let category = categories.first(where: { $0.id == id }), let index = todos.firstIndex(where: { $0.id == todo.id }) else { return }
        let list = home(category)
        var moved = todos[index]
        moved.move(to: list)
        withAnimation(.change) { todos[index] = moved }
        save(failure: "Couldn't move the to-do.") {
            try await moneta.todos.move(todo.id, to: list)
        } undo: { [self] in
            if let index = todos.firstIndex(where: { $0.id == todo.id }) { todos[index].move(to: todo.listId) }
        }
    }

    func addCategory(_ name: String, look: Category.Look) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = named(name) { return selected = existing.id }
        let id = Todo.newID()
        looks[id] = look
        withAnimation(.change) {
            lists.append(.list(id: id, name: name, look: look))
            selected = id
        }
        save(failure: "Couldn't add the category.") {
            try await moneta.todos.addList(name: name, id: id, look: look)
        } undo: { [self] in
            lists.removeAll { $0.id == id }
            looks[id] = nil
        }
    }

    func style(_ category: Category, as look: Category.Look) {
        let old = self.look(of: category)
        show(look, for: category.id)
        if category.id == Todo.reminders { return }
        sendLook(look, of: category.id, replacing: old)
    }

    func rename(_ category: Category, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let old = lists.first(where: { $0.id == category.id })?.name, name != old,
              named(name).map({ $0.id == category.id }) ?? true else { return }
        show(name, for: category)
        save(failure: "Couldn't rename the category.") {
            try await moneta.todos.renameList(category.id, to: name)
        } undo: { [self] in
            show(old, for: category)
        }
    }

    private func named(_ name: String) -> Category? {
        categories.first { $0.name.lowercased() == name.lowercased() } ?? categories.first { $0.id == name.lowercased() }
    }

    private func show(_ name: String, for category: Category) {
        guard let index = lists.firstIndex(where: { $0.id == category.id }) else { return }
        lists[index] = .list(id: category.id, name: name, look: look(of: category))
    }

    func reorder(_ id: String, to index: Int, among shown: [Category]) {
        let before = sharedLists, old = placed, current = categories.map(\.id)
        let order = CategoryOrder.move(id, to: index, among: shown.map(\.id), in: current)
        guard order != current else { return }
        arrange(order)
        let moved = sharedLists
        let previous = moved.firstIndex(of: id).flatMap { $0 > 0 ? moved[$0 - 1] : nil }
        unsharedSettings[Self.orderKey] = nil
        save(failure: "Couldn't move the category.") {
            if moved != before { try await moneta.todos.reorderList(id, after: previous) }
            try await moneta.todos.saveSetting(Self.orderKey, order.joined(separator: ","))
        } undo: { [self] in
            arrange(before)
            placed = old
        }
    }

    private func arrange(_ order: [String]) {
        lists = order.compactMap { id in lists.first { $0.id == id } } + lists.filter { !order.contains($0.id) }
        placed = order
    }

    func remove(_ category: Category) {
        guard category.id != Todo.inbox, let position = lists.firstIndex(where: { $0.id == category.id }) else { return }
        let look = looks[category.id], held = Set(todos.filter(category.holds).map(\.id))
        looks[category.id] = nil
        withAnimation(.change) {
            lists.removeAll { $0.id == category.id }
            for index in todos.indices where held.contains(todos[index].id) { todos[index].listId = Todo.inbox }
        }
        save(failure: "Couldn't remove the category.") {
            try await moneta.todos.dissolveList(category.id)
        } undo: { [self] in
            looks[category.id] = look
            lists.insert(category, at: min(position, lists.count))
            for index in todos.indices where held.contains(todos[index].id) { todos[index].listId = home(category) }
        }
    }

    func clear() {
        liveDesign.clear()
        session += 1
        last?.cancel()
        last = nil
        reading?.cancel()
        reading = nil
        showing = nil
        saving = 0
        stale = false
        syncing?.cancel()
        syncing = nil
        outdated = true
        status = .loading
        todos = []
        opened = nil
        lists = [.inbox]
        placed = []
        looks = [:]
        unshared = []
        unsharedSettings = [:]
        sharedSettings = []
        styled = []
        hasUnsent = false
        groupsByDate = true
        selected = Category.all.id
        finished = [:]
        checked = [:]
        blockChanges = BlockChanges()
        rolled = [:]
        carried = nil
        sliding = nil
        leaving = []
        held = nil
        undoable = nil
        slidOpen = nil
        dropped = nil
        do {
            try moneta.todos.clear()
        } catch {
            Self.log.error("Clearing the saved to-dos failed: \(error.localizedDescription)")
        }
    }

    func save<Saved: Sendable>(failure: String, _ call: @escaping @Sendable () async throws -> Saved, saved: @escaping @MainActor (Saved) -> Void = { _ in },
                                       undo: @escaping @MainActor () -> Void) {
        guard EventStore.fixture == nil else { return }
        saving += 1
        changes += 1
        let started = session
        last = Task { [last] in
            await withTaskCancellationHandler { await last?.value } onCancel: { last?.cancel() }
            guard session == started else { return }
            do {
                let result = try await call()
                if session == started { saved(result) }
            } catch {
                Self.log.error("Saving a to-do failed: \(error.localizedDescription)")
                guard session == started else { return }
                eventStore.failure = failure
                withAnimation(.change) { undo() }
                outdated = true
            }
            guard session == started else { return }
            saving -= 1
            if saving == 0 { Task { await load() } }
        }
    }
}
