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
    }

    private static let key = "phoneReminders"
    private static let leave = Duration.milliseconds(1500)

    private(set) var on = UserDefaults.standard.bool(forKey: key)
    private(set) var denied = false
    private(set) var items: [Item] = []
    private(set) var done: Set<String> = []
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var taps: [String: Int] = [:]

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
        items = []
    }

    func load() async {
        guard on else { return }
        if EventStore.fixture != nil {
            return items = [
                Item(id: "1", title: "Water the plants", due: .now, timed: false),
                Item(id: "2", title: "Pick up the parcel", due: .now + 86400, timed: false),
                Item(id: "3", title: "Ask the landlord about the kitchen window and the new keys", due: nil, timed: false),
            ]
        }
        let allowed = (try? await access.requestFullAccessToReminders()) == true
        denied = !allowed
        guard allowed else { return items = [] }
        watch()
        let latest = await Self.read()
        guard on, latest != items else { return }
        withAnimation(.settle) { items = latest }
    }

    func toggle(_ item: Item) {
        let tap = taps[item.id, default: 0] + 1
        taps[item.id] = tap
        withAnimation(.change) { done.formSymmetricDifference([item.id]) }
        guard done.contains(item.id) else { return }
        Task {
            try? await Task.sleep(for: Self.leave)
            guard taps[item.id] == tap else { return }
            let saved = EventStore.fixture != nil || complete(item.id)
            withAnimation(.settle) {
                done.remove(item.id)
                if saved { items.removeAll { $0.id == item.id } }
            }
            if !saved { eventStore.failure = "Couldn't check off the reminder." }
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
        self.init(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due.flatMap { Calendar.current.date(from: $0) }, timed: due?.hour != nil)
    }
}

struct ReminderRows: View {
    var body: some View {
        ForEach(phoneReminders.items) { item in
            let done = phoneReminders.done.contains(item.id)
            RowLine(title: item.title, done: done) {
                Checkbox(done: done) { phoneReminders.toggle(item) }
                    .scaleEffect(TodoList.box / Grid.mark)
                    .rowMark()
                    .contentShape(.rect)
                    .highPriorityGesture(TapGesture().onEnded { phoneReminders.toggle(item) })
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
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { phoneReminders.toggle(item) }
        }
        .hotReload()
    }
}
