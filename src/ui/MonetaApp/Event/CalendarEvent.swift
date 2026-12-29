import Moneta
import SwiftUI

struct CalendarEvent: Hashable, Identifiable {
    struct Place: Hashable {
        let id: String
        let calendar: String
        let start: Date?
    }

    @MainActor static var over: Double { preferences.saved.fadesPast ? 0.7 : 1 }

    let id: String
    let title: String
    var start: Date
    var end: Date
    var allDay = false
    let tone: Tone
    var answer = Event.Response.accepted
    var calendar = ""
    var occurrence: Occurrences.Occurrence?
    var detail: String?
    var fromHealth = false
    var todoID: String?
    var finished = false
    var repeats = false

    var place: Place { Place(id: id, calendar: calendar, start: repeats ? start : nil) }

    var declined: Bool { answer == .declined }

    @MainActor var todo: Todo? { todoID.flatMap { id in todoStore.todos.first { $0.id == id } } }

    @MainActor var done: Bool {
        guard let todo else { return false }
        return todo.repeat == nil ? todoStore.isDone(todo) : todoStore.checked[id] ?? finished
    }

    var label: String { title.isEmpty ? "(No title)" : title }

    var inAllDayRow: Bool { allDay || !fromHealth && end >= Calendar.current.date(byAdding: .day, value: 1, to: start)! }

    var duration: String { Self.duration(minutes: Int(end.timeIntervalSince(start) / 60)) }

    static func duration(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    var when: String {
        let last = allDay ? max(end - 1, start) : end
        if !Calendar.current.isDate(start, inSameDayAs: last) { return EventForm.day(start) + " \u{2013} " + EventForm.day(last) }
        return allDay ? "All day" : EventForm.clock(start) + " \u{2013} " + EventForm.clock(end)
    }

    var spoken: String {
        let state: String? = switch answer {
        case .needsAction: "invited"
        case .tentative: "maybe"
        case .declined: "declined"
        case .accepted: nil
        }
        return [when, state].compactMap(\.self).joined(separator: ", ")
    }

    func overlaps(_ day: Date) -> Bool {
        start < Calendar.current.date(byAdding: .day, value: 1, to: day)! && end > day
    }
}

extension View {
    func speaks(_ event: CalendarEvent) -> some View {
        let todo = event.todo, done = event.done
        return accessibilityElement(children: .ignore)
            .accessibilityLabel(event.label)
            .accessibilityValue(event.spoken + (done ? ", done" : ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityActions {
                if todo != nil { Button(done ? "Mark as not done" : "Mark as done") { todoStore.check(event) } }
            }
    }
}

extension CalendarEvent {
    init(_ event: Event, in zone: TimeZone) {
        let color = EventForm.hex(event.colorId) ?? event.color
        self.init(id: event.id, title: event.summary ?? "", start: event.start.instant(in: zone), end: event.end.instant(in: zone), allDay: event.start.isDay,
                  tone: Tone(hex: color), answer: event.myAnswer ?? .accepted, calendar: event.calendar ?? "", todoID: event.todo, finished: event.done,
                  repeats: event.recurrence?.isEmpty == false)
    }
}

extension [CalendarEvent] {
    var inDayOrder: [CalendarEvent] {
        sorted { ($0.inAllDayRow ? 0 : 1, $0.start, $0.title, $0.id) < ($1.inAllDayRow ? 0 : 1, $1.start, $1.title, $1.id) }
    }
}
