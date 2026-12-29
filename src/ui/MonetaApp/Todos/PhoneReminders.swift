import EventKit
import Moneta
import SwiftUI

@MainActor let phoneReminders = PhoneReminders()

@MainActor @Observable final class PhoneReminders {
    struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let due: Date?
        let timed: Bool
        var repeats = false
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
    @ObservationIgnored private var frames: [String: CGRect] = [:]
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?

    var open: Int { items.count { checking[$0.id] == nil } }

    func isDone(_ item: Item) -> Bool { checking[item.id] != nil }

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
        (items, checking) = ([], [:])
    }

    func load() async {
        guard on else { return }
        if EventStore.fixture != nil {
            return items = arranged([
                Item(id: "1", title: "Water the plants", due: .now, timed: false),
                Item(id: "2", title: "Pick up the parcel", due: .now + 86400, timed: false),
                Item(id: "3", title: "Ask the landlord about the kitchen window and the new keys", due: nil, timed: false),
                Item(id: "4", title: "Take vitamins", due: .now, timed: false, repeats: true),
            ])
        }
        let allowed = (try? await access.requestFullAccessToReminders()) == true
        denied = !allowed
        guard allowed else { return items = [] }
        watch()
        let latest = arranged(await Self.read())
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

    func toggle(_ item: Item) {
        guard !item.repeats else { return }
        if let task = checking[item.id] {
            task.cancel()
            return withAnimation(.change) { checking[item.id] = nil }
        }
        withAnimation(.change) {
            checking[item.id] = Task {
                try? await Task.sleep(for: Self.leave)
                guard !Task.isCancelled else { return }
                let saved = EventStore.fixture != nil || complete(item.id)
                withAnimation(.settle) {
                    checking[item.id] = nil
                    if saved { items.removeAll { $0.id == item.id } }
                }
                if !saved { eventStore.failure = "Couldn't check off the reminder." }
            }
        }
    }

    private func complete(_ id: String) -> Bool {
        guard let reminder = access.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        reminder.isCompleted = true
        do {
            try access.save(reminder, commit: true)
            return true
        } catch {
            access.reset()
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
        return found.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
    }
}

private extension PhoneReminders.Item {
    init(_ reminder: EKReminder) {
        let due = reminder.dueDateComponents
        self.init(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due.flatMap { Calendar.current.date(from: $0) }, timed: due?.hour != nil, repeats: reminder.hasRecurrenceRules)
    }
}

struct ReminderRows: View {
    let live: Bool

    var body: some View {
        ForEach(phoneReminders.items) { item in
            let done = phoneReminders.isDone(item)
            RowLine(title: item.title, done: done) {
                if item.repeats {
                    Image(systemName: "arrow.trianglehead.2.clockwise").font(.symbol(13, weight: .semibold)).foregroundStyle(Color.soft).rowMark()
                        .accessibilityLabel("Repeats")
                } else {
                    Checkbox(done: done) { phoneReminders.toggle(item) }
                        .scaleEffect(TodoList.box / Grid.mark)
                        .rowMark()
                        .contentShape(.rect)
                        .highPriorityGesture(TapGesture().onEnded { phoneReminders.toggle(item) })
                }
            } trailing: {
                if let due = item.due {
                    Text(item.timed && Calendar.current.isDateInToday(due) ? EventForm.clock(due) : Due.name(due))
                        .font(.text(13, weight: 500))
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.trailing, TodoList.side)
            .accessibilityElement(children: .combine)
            .accessibilityValue(done ? "Done" : "")
            .accessibilityAddTraits(item.repeats ? [] : .isButton)
            .accessibilityAction { phoneReminders.toggle(item) }
            .background(phoneReminders.held?.id == item.id ? Color.raised : .clear)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if live { phoneReminders.measured(item.id, $0) } }
            .offset(y: phoneReminders.held?.id == item.id ? phoneReminders.held?.shift ?? 0 : 0)
            .zIndex(phoneReminders.held?.id == item.id ? 1 : 0)
        }
        .hotReload()
    }
}
