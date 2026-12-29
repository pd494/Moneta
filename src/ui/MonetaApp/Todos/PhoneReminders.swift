import EventKit
import Moneta
import SwiftUI
import os

@MainActor let phoneReminders = PhoneReminders()

@MainActor @Observable final class PhoneReminders {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "reminders")
    private static let key = "phoneReminders"
    nonisolated private static let kept: TimeInterval = 30 * 86_400

    private(set) var on = UserDefaults.standard.bool(forKey: key)
    private(set) var denied = false
    @ObservationIgnored private var refused: Set<String> = []
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?

    var shown: Bool { on && !denied }

    func show(_ on: Bool) {
        turn(on)
        Task { await todoStore.reread() }
    }

    func clear() {
        turn(false)
        denied = false
    }

    private func turn(_ on: Bool) {
        self.on = on
        UserDefaults.standard.set(on, forKey: Self.key)
        watching?.cancel()
        watching = nil
        refused = []
    }

    func sync() async throws -> Bool {
        guard on else { return false }
        let allowed = (try? await access.requestFullAccessToReminders()) == true, turned = denied == allowed
        denied = !allowed
        guard allowed else { return turned }
        watch()
        guard let found = await Self.read() else { return turned }
        let lists = Set(access.calendars(for: .reminder).map(\.calendarIdentifier))
        let (changed, sending) = try await moneta.todos.follow(found, in: lists)
        for change in sending { try await send(change) }
        return changed || turned
    }

    private func send(_ change: PhoneReminderChange) async throws {
        var saved = change.new
        do {
            let reminder = change.old.flatMap { find($0.item) }
            if change.old != nil, reminder == nil { return }
            if let new = change.new {
                let reminder = reminder ?? EKReminder(eventStore: access)
                if reminder.calendar == nil { reminder.calendar = access.defaultCalendarForNewReminders() }
                reminder.take(new, over: change.old)
                try access.save(reminder, commit: true)
                saved?.item = reminder.calendarItemIdentifier
                saved?.list = reminder.calendar.calendarIdentifier
            } else if let reminder {
                try access.remove(reminder, commit: true)
            }
        } catch {
            access.reset()
            Self.log.error("Saving a reminder failed: \(error.localizedDescription)")
            if change.old != nil || refused.insert(change.todo).inserted { eventStore.failure = "Couldn't save the change to Apple Reminders." }
            guard change.old != nil else { return }
        }
        try await moneta.todos.link(change.todo, to: saved)
    }

    private func find(_ item: String) -> EKReminder? {
        if let found = access.calendarItem(withIdentifier: item) as? EKReminder { return found }
        access.reset()
        return access.calendarItem(withIdentifier: item) as? EKReminder
    }

    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) { await todoStore.load() }
        }
    }

    @concurrent private static func read() async -> [PhoneReminder]? {
        let store = EKEventStore()
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let done = store.predicateForCompletedReminders(withCompletionDateStarting: .now - kept, ending: nil, calendars: nil)
        var found: [PhoneReminder] = []
        for predicate in [open, done] {
            let part = await withCheckedContinuation { reply in
                store.fetchReminders(matching: predicate) { reply.resume(returning: $0?.map(PhoneReminder.init)) }
            }
            guard let part else { return nil }
            found += part
        }
        withExtendedLifetime(store) {}
        return found
    }
}

private extension PhoneReminder {
    init(_ reminder: EKReminder) {
        let parts = reminder.dueDateComponents
        let due = parts.flatMap { gregorian.date(from: $0) }.map { Due($0, timed: parts?.hour != nil) }
        let priority: Priority? = switch reminder.priority {
        case 1...4: .high
        case 5: .medium
        case 6...9: .low
        default: nil
        }
        self.init(item: reminder.calendarItemIdentifier, list: reminder.calendar?.calendarIdentifier ?? "", title: reminder.title ?? "", notes: reminder.notes, due: due,
                  repeat: reminder.recurrenceRules?.first.map(Repeat.init), priority: priority, completedAt: reminder.isCompleted ? reminder.completionDate ?? .now : nil)
    }
}

private extension EKReminder {
    func take(_ new: PhoneReminder, over old: PhoneReminder?) {
        if new.title != old?.title { title = new.title }
        if new.notes != old?.notes { notes = new.notes }
        if new.due != old?.due {
            if let was = old?.due?.start { alarms?.filter { $0.absoluteDate == was }.forEach(removeAlarm) }
            let parts: Set<Calendar.Component> = [.year, .month, .day]
            dueDateComponents = new.due.map { gregorian.dateComponents($0.timed ? parts.union([.hour, .minute]) : parts, from: $0.start) }
            if let due = new.due, due.timed { addAlarm(EKAlarm(absoluteDate: due.start)) }
        }
        if new.repeat != old?.repeat {
            recurrenceRules?.forEach(removeRecurrenceRule)
            if let rule = new.repeat.flatMap({ EKRecurrenceRule($0) }) { addRecurrenceRule(rule) }
        }
        if new.priority != old?.priority { priority = [.high: 1, .medium: 5, .low: 9][new.priority] ?? 0 }
        if (new.completedAt != nil) != (old?.completedAt != nil) { completionDate = new.completedAt }
    }
}

private var gregorian: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar
}

private let units: [(name: String, frequency: EKRecurrenceFrequency)] = [("DAILY", .daily), ("WEEKLY", .weekly), ("MONTHLY", .monthly), ("YEARLY", .yearly)]

private extension Repeat {
    init(_ rule: EKRecurrenceRule) {
        var parts = ["FREQ=" + (units.first { $0.frequency == rule.frequency }?.name ?? "DAILY")]
        if rule.interval > 1 { parts.append("INTERVAL=\(rule.interval)") }
        if let days = rule.daysOfTheWeek, !days.isEmpty {
            parts.append("BYDAY=" + days.map { ($0.weekNumber == 0 ? "" : "\($0.weekNumber)") + weekdayCodes[$0.dayOfTheWeek.rawValue - 1] }.joined(separator: ","))
        }
        if let days = rule.daysOfTheMonth, !days.isEmpty { parts.append("BYMONTHDAY=" + days.map(\.stringValue).joined(separator: ",")) }
        if let months = rule.monthsOfTheYear, !months.isEmpty { parts.append("BYMONTH=" + months.map(\.stringValue).joined(separator: ",")) }
        if let place = rule.setPositions?.first { parts.append("BYSETPOS=\(place)") }
        if let count = rule.recurrenceEnd?.occurrenceCount, count > 0 { parts.append("COUNT=\(count)") }
        if let end = rule.recurrenceEnd?.endDate { parts.append("UNTIL=" + end.formatted(until)) }
        self.init(rule: parts.joined(separator: ";"))
    }
}

private let until = Date.VerbatimFormatStyle(
    format: "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)Z",
    timeZone: .gmt, calendar: Calendar(identifier: .gregorian))

private extension EKRecurrenceRule {
    convenience init?(_ repeats: Repeat) {
        let fields = repeats.fields
        guard let unit = units.first(where: { $0.name == fields["FREQ"] }) else { return nil }
        let numbers = { (key: String) in fields[key]?.split(separator: ",").compactMap { Int($0) }.map { NSNumber(value: $0) } }
        let days = fields["BYDAY"]?.split(separator: ",").compactMap { day in
            weekdayCodes.firstIndex(of: String(day.suffix(2))).flatMap { EKWeekday(rawValue: $0 + 1) }.map { EKRecurrenceDayOfWeek($0, weekNumber: Int(day.dropLast(2)) ?? 0) }
        }
        let count = fields["COUNT"].flatMap { Int($0) }.map { max($0, 1) }.map { EKRecurrenceEnd(occurrenceCount: $0) }
        let last = fields["UNTIL"].flatMap { try? until.parseStrategy.parse($0.count == 8 ? $0 + "T235959Z" : $0) }.map { EKRecurrenceEnd(end: $0) }
        self.init(recurrenceWith: unit.frequency, interval: max(fields["INTERVAL"].flatMap { Int($0) } ?? 1, 1), daysOfTheWeek: days, daysOfTheMonth: numbers("BYMONTHDAY"),
                  monthsOfTheYear: numbers("BYMONTH"), weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: numbers("BYSETPOS"), end: count ?? last)
    }
}
