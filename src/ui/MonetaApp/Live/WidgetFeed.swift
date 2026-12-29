import Moneta
import SwiftUI
import WidgetKit
import os

@MainActor let widgetFeed = WidgetFeed()

@MainActor final class WidgetFeed {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "widgets")
    private static let days = 8
    private static let pause = Duration.seconds(2)

    private var saved = WidgetSnapshot.saved()
    private var following = false
    private var named: [String]?

    func follow() async {
        following = true
        for await next in Observations({ @MainActor in self.latest() }) {
            save(next)
            do { try await Task.sleep(for: Self.pause) } catch { return }
        }
    }

    func save() { save(latest()) }

    func finish(_ todo: String) {
        guard !following, var next = saved else { return }
        next.todos.removeAll { $0.id == todo }
        next.lastDone = Calendar.current.startOfDay(for: .now)
        write(next)
    }

    func clear() {
        following = false
        nameTodos([])
        guard saved != nil else { return }
        saved = nil
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func save(_ next: WidgetSnapshot?) {
        guard following, let next, next != saved else { return }
        write(next)
    }

    private func write(_ next: WidgetSnapshot) {
        do {
            try next.save()
            nameTodos(next.todos.map(\.title))
            saved = next
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            Self.log.error("Saving the widget snapshot failed: \(error.localizedDescription)")
        }
    }

    private func nameTodos(_ titles: [String]) {
        guard titles != named else { return }
        named = titles
        MonetaShortcuts.updateAppShortcutParameters()
    }

    private func latest() -> WidgetSnapshot? {
        let drawn = eventStore.drawn
        let hasEvents = drawn.version > 0 || !drawn.rows.isEmpty
        let hasTodos = todoStore.status == .loaded
        guard hasEvents || hasTodos else { return nil }
        var next = saved ?? WidgetSnapshot(knowsTodos: false)
        next.zone = preferences.saved.zone
        if hasEvents {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: .now)
            next.eventsEnd = calendar.date(byAdding: .day, value: Self.days, to: today)!
            next.events = eventStore.rows(in: DateInterval(start: today, end: next.eventsEnd)).filter { !$0.declined }.compactMap(event)
        }
        if hasTodos {
            let times = hasEvents ? drawn.blocks : Dictionary(next.todos.compactMap { todo in todo.time.map { (todo.id, $0) } }) { $1 }
            let done = todoStore.todos.filter(todoStore.isDone)
            let ids = Set(todoStore.todos.map(\.id))
            let open = todoStore.todos.filter { !todoStore.isDone($0) && $0.parentId.map(ids.contains) != true }
            next.todos = open.map { todo($0, at: times[$0.id]) }
            next.knowsTodos = true
            next.lastDone = done.map { Calendar.current.startOfDay(for: $0.completedAt ?? .now) }.max()
        }
        return next
    }

    private func event(_ row: CalendarEvent) -> WidgetSnapshot.Event? {
        guard let event = eventStore.event(row) else { return nil }
        return WidgetSnapshot.Event(
            id: "\(row.calendar)/\(row.id)/\(Int(row.start.timeIntervalSince1970))", title: row.label, start: row.start, end: row.end, allDay: row.allDay,
            color: EventForm.hex(event.colorId) ?? event.color, calendar: eventStore.calendar(of: event).map { EventStore.label($0) }, todo: event.todo)
    }

    private func todo(_ todo: Todo, at time: Date?) -> WidgetSnapshot.Todo {
        let category = todoStore.category(of: todo)
        let emoji: String? = if case .emoji(let emoji) = category.icon { emoji } else { nil }
        return WidgetSnapshot.Todo(id: todo.id, title: todo.title, category: category.name, emoji: emoji, time: time, due: todo.dueDate(in: .current))
    }
}
