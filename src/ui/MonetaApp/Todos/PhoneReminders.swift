import EventKit
import Moneta
import SwiftUI

@MainActor let phoneReminders = PhoneReminders()

@MainActor @Observable final class PhoneReminders {
    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        var title: String
        var notes: String?
        var due: Due?
        var repeats = false

        var todo: Todo {
            var todo = Todo(id: id, title: title, listId: Category.reminders.id)
            (todo.notes, todo.due) = (notes, due)
            return todo
        }
    }

    struct Held: Equatable {
        let id: String
        let grab: CGFloat
        var middle: CGFloat
        var finger: CGFloat

        var shift: CGFloat { finger - grab - middle }
    }

    private static let key = "phoneReminders"
    private static let orderKey = "phoneRemindersOrder"
    private static let leave = Duration.milliseconds(1500)

    private(set) var on = UserDefaults.standard.bool(forKey: key)
    private(set) var denied = false
    private(set) var items: [Item] = []
    private var checking: [String: Task<Void, Never>] = [:]
    private(set) var held: Held?
    @ObservationIgnored private var deleted: Set<String> = []
    @ObservationIgnored private var seeded = false
    @ObservationIgnored private var frames: [String: CGRect] = [:]
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?

    var open: Int { items.count { checking[$0.id] == nil } }

    func isDone(_ id: String) -> Bool { checking[id] != nil || !deleted.contains(id) && !items.contains { $0.id == id } }

    func repeats(_ id: String) -> Bool { items.first { $0.id == id }?.repeats == true }

    func has(rowAt point: CGPoint) -> Bool { items.contains { frames[$0.id]?.contains(point) == true } }

    func show(_ on: Bool) {
        turn(on)
        Task { await load() }
    }

    func clear() {
        turn(false)
        denied = false
    }

    private func turn(_ on: Bool) {
        self.on = on
        UserDefaults.standard.set(on, forKey: Self.key)
        guard !on else { return }
        watching?.cancel()
        watching = nil
        checking.values.forEach { $0.cancel() }
        (items, checking, seeded) = ([], [:], false)
    }

    func load() async {
        guard on else { return }
        if EventStore.fixture != nil {
            guard !seeded else { return }
            seeded = true
            return items = arranged([
                Item(id: "1", title: "Water the plants", due: Due(.now, timed: false)),
                Item(id: "2", title: "Pick up the parcel", due: Due(.now + 86400, timed: false)),
                Item(id: "3", title: "Ask the landlord about the kitchen window and the new keys"),
                Item(id: "4", title: "Take vitamins", due: Due(.now, timed: false), repeats: true),
            ])
        }
        let allowed = (try? await access.requestFullAccessToReminders()) == true
        denied = !allowed
        guard allowed else { return items = [] }
        watch()
        let latest = arranged(await Self.read()).filter { !deleted.contains($0.id) }
        guard on, held == nil, latest != items else { return }
        withAnimation(.settle) { items = latest }
    }

    func measured(_ id: String, _ frame: CGRect) {
        frames[id] = frame
        if held?.id == id { held?.middle = frame.midY }
    }

    func drag(_ state: UIGestureRecognizer.State, to point: CGPoint) {
        switch state {
        case .began:
            guard let item = items.first(where: { frames[$0.id]?.contains(point) == true }), let frame = frames[item.id] else { return }
            withAnimation(.change) { held = Held(id: item.id, grab: point.y - frame.midY, middle: frame.midY, finger: point.y) }
        case .changed:
            guard let id = held?.id, let from = items.firstIndex(where: { $0.id == id }) else { return }
            held?.finger = point.y
            let to = items.count { $0.id != id && (frames[$0.id]?.midY ?? .infinity) < point.y }
            guard to != from else { return }
            withAnimation(.change) { items.insert(items.remove(at: from), at: to) }
        default:
            guard held != nil else { return }
            UserDefaults.standard.set(items.map(\.id), forKey: Self.orderKey)
            withAnimation(.change) { held = nil }
        }
    }

    private func arranged(_ found: [Item]) -> [Item] {
        let saved = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []
        let places = Dictionary(saved.enumerated().map { ($1, $0) }) { first, _ in first }
        return found.enumerated().sorted { (places[$0.element.id] ?? saved.count, $0.offset) < (places[$1.element.id] ?? saved.count, $1.offset) }.map(\.element)
    }

    func toggle(_ id: String) {
        guard let item = items.first(where: { $0.id == id }), !item.repeats else { return }
        if let task = checking[id] {
            task.cancel()
            return withAnimation(.change) { checking[id] = nil }
        }
        withAnimation(.change) {
            checking[id] = Task {
                try? await Task.sleep(for: Self.leave)
                guard !Task.isCancelled else { return }
                let saved = save(id, failure: "Couldn't check off the reminder.") { $0.isCompleted = true }
                withAnimation(.settle) {
                    checking[id] = nil
                    if saved { items.removeAll { $0.id == id } }
                }
            }
        }
    }

    func add(_ todo: Todo) {
        var id = todo.id
        if EventStore.fixture != nil {
            withAnimation(.change) { items.append(Item(id: id, title: todo.title, notes: todo.notes, due: todo.due, repeats: todo.repeat != nil)) }
        } else {
            let reminder = EKReminder(eventStore: access)
            reminder.calendar = access.defaultCalendarForNewReminders()
            reminder.take(todo, over: Todo(title: ""))
            if let rule = todo.repeat.flatMap({ EKRecurrenceRule($0) }) { reminder.addRecurrenceRule(rule) }
            guard save("Couldn't add the reminder.", { try access.save(reminder, commit: true) }) else { return }
            id = reminder.calendarItemIdentifier
        }
        Task { [id] in
            await load()
            todoStore.added = id
        }
    }

    func change(_ old: Todo, to new: Todo) {
        guard save(old.id, failure: "Couldn't save the reminder.", { $0.take(new, over: old) }), let index = items.firstIndex(where: { $0.id == old.id }) else { return }
        withAnimation(.change) { items[index] = Item(id: old.id, title: new.title, notes: new.notes, due: new.due, repeats: items[index].repeats) }
    }

    func delete(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items[index]
        checking.removeValue(forKey: id)?.cancel()
        deleted.insert(id)
        withAnimation(.change) { _ = items.remove(at: index) }
        todoStore.hold("Reminder deleted") { [self] in
            deleted.remove(id)
            guard on else { return }
            withAnimation(.change) { items.insert(item, at: min(index, items.count)) }
            Task { await load() }
        } send: { [self] in
            let gone = EventStore.fixture != nil || save("Couldn't delete the reminder.") {
                if let reminder = access.calendarItem(withIdentifier: id) as? EKReminder { try access.remove(reminder, commit: true) }
            }
            if !gone { deleted.remove(id) }
            Task { await load() }
        }
    }

    private func save(_ id: String, failure: String, _ change: (EKReminder) -> Void) -> Bool {
        EventStore.fixture != nil || save(failure) {
            guard let reminder = access.calendarItem(withIdentifier: id) as? EKReminder else { throw CocoaError(.fileNoSuchFile) }
            change(reminder)
            try access.save(reminder, commit: true)
        }
    }

    private func save(_ failure: String, _ work: () throws -> Void) -> Bool {
        do {
            try work()
            return true
        } catch {
            access.reset()
            eventStore.failure = failure
            return false
        }
    }

    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) { await load() }
        }
    }

    @concurrent private static func read() async -> [Item] {
        let store = EKEventStore(), open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let found = await withCheckedContinuation { reply in
            store.fetchReminders(matching: open) { reply.resume(returning: ($0 ?? []).map(Item.init)) }
        }
        withExtendedLifetime(store) {}
        return found.sorted { ($0.due?.start ?? .distantFuture, $0.title) < ($1.due?.start ?? .distantFuture, $1.title) }
    }
}

private extension PhoneReminders.Item {
    init(_ reminder: EKReminder) {
        let parts = reminder.dueDateComponents
        let due = parts.flatMap { Calendar.current.date(from: $0) }.map { Due($0, timed: parts?.hour != nil) }
        self.init(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", notes: reminder.notes, due: due, repeats: reminder.hasRecurrenceRules)
    }
}

private extension EKReminder {
    func take(_ new: Todo, over old: Todo) {
        if new.title != old.title { title = new.title }
        if new.notes != old.notes { notes = new.notes }
        guard new.due != old.due else { return }
        if let was = old.due?.start { alarms?.filter { $0.absoluteDate == was }.forEach(removeAlarm) }
        let parts: Set<Calendar.Component> = [.year, .month, .day]
        dueDateComponents = new.due.map { Calendar.current.dateComponents($0.timed ? parts.union([.hour, .minute]) : parts, from: $0.start) }
        if let due = new.due, due.timed { addAlarm(EKAlarm(absoluteDate: due.start)) }
    }
}

extension EKRecurrenceRule {
    private static let units: [String: EKRecurrenceFrequency] = ["DAILY": .daily, "WEEKLY": .weekly, "MONTHLY": .monthly, "YEARLY": .yearly]
    private static let weekdays = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
    private static let known: Set = ["FREQ", "INTERVAL", "BYDAY", "BYMONTHDAY", "BYMONTH", "COUNT"]

    convenience init?(_ repeats: Repeat) {
        let fields = repeats.fields
        guard let unit = fields["FREQ"].flatMap({ Self.units[$0] }), Self.known.isSuperset(of: fields.keys) else { return nil }
        let numbers = { (key: String) in fields[key]?.split(separator: ",").compactMap { Int($0) }.map { NSNumber(value: $0) } }
        let days = fields["BYDAY"]?.split(separator: ",").compactMap { day in
            Self.weekdays.firstIndex(of: String(day.suffix(2))).flatMap { EKWeekday(rawValue: $0 + 1) }.map { EKRecurrenceDayOfWeek($0, weekNumber: Int(day.dropLast(2)) ?? 0) }
        }
        self.init(recurrenceWith: unit, interval: fields["INTERVAL"].flatMap { Int($0) } ?? 1, daysOfTheWeek: days, daysOfTheMonth: numbers("BYMONTHDAY"),
                  monthsOfTheYear: numbers("BYMONTH"), weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil,
                  end: fields["COUNT"].flatMap { Int($0) }.map { EKRecurrenceEnd(occurrenceCount: $0) })
    }
}

struct ReminderRows: View {
    let live: Bool
    let open: (Todo) -> Void

    var body: some View {
        ForEach(phoneReminders.items) { item in
            let done = phoneReminders.isDone(item.id)
            RowLine(title: item.title, done: done) {
                if item.repeats {
                    RepeatMark().rowMark()
                } else {
                    Checkbox(done: done) { phoneReminders.toggle(item.id) }
                        .scaleEffect(TodoList.box / Grid.mark)
                        .rowMark()
                        .contentShape(.rect)
                        .highPriorityGesture(TapGesture().onEnded { phoneReminders.toggle(item.id) })
                }
            } trailing: {
                if let due = item.due {
                    Text(due.timed && Calendar.current.isDateInToday(due.start) ? EventForm.clock(due.start) : Due.name(due.start))
                        .font(.text(13, weight: 500))
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.trailing, TodoList.side)
            .contentShape(.rect)
            .onTapGesture { open(item.todo) }
            .accessibilityElement(children: .combine)
            .accessibilityValue(done ? "Done" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open(item.todo) }
            .accessibilityActions {
                if !item.repeats { Button(done ? "Mark as not done" : "Mark as done") { phoneReminders.toggle(item.id) } }
                Button("Delete") { phoneReminders.delete(item.id) }
            }
            .modifier(SlideToDelete(id: item.id, verb: "Delete") { phoneReminders.delete(item.id) })
            .background(phoneReminders.held?.id == item.id ? Color.raised : .clear)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if live { phoneReminders.measured(item.id, $0) } }
            .offset(y: phoneReminders.held?.id == item.id ? phoneReminders.held?.shift ?? 0 : 0)
            .zIndex(phoneReminders.held?.id == item.id ? 1 : 0)
        }
        .hotReload()
    }
}

struct RepeatMark: View {
    var body: some View {
        Image(systemName: "arrow.trianglehead.2.clockwise").font(.symbol(13, weight: .semibold)).foregroundStyle(Color.soft)
            .accessibilityLabel("Repeats")
    }
}
