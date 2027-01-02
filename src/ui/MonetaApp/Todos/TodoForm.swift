import Moneta
import SwiftUI

struct TodoForm: Equatable {
    struct Step: Identifiable, Hashable {
        var id = Todo.newID()
        var title: String
    }

    var title: String
    var notes: String
    var list: String
    var due: Due?
    var minutes: Int?
    var reminders: [Int]?
    var priority: Priority?
    var repeats: EventForm.Repeat
    var steps: [Step]

    init(_ todo: Todo, steps: [Todo]) {
        title = todo.title
        notes = todo.notes ?? ""
        list = todo.listId
        due = todo.due
        minutes = todo.estimateMinutes
        priority = todo.priority
        repeats = todo.cadence
        self.steps = steps.map { Step(id: $0.id, title: $0.title) }
    }

    func todo(from old: Todo, initial: TodoForm) -> Todo {
        var todo = old
        todo.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes != initial.notes { todo.notes = notes }
        if list != initial.list { todo.move(to: list) }
        if due != initial.due || repeats != initial.repeats { todo.due = due }
        if minutes != initial.minutes { todo.estimateMinutes = minutes }
        todo.priority = priority
        if repeats != initial.repeats || repeats.followsDate && due != initial.due { todo.repeat = rule }
        return todo
    }

    func finished(adding next: Step) -> TodoForm {
        var form = self
        form.steps = (steps + [next]).compactMap { step in
            let title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? nil : Step(id: step.id, title: title)
        }
        return form
    }

    mutating func startRepeating() {
        guard due == nil, let rule else { return }
        due = try? rule.next(after: nil, in: .current, inclusive: true)
    }

    @MainActor var alerts: [Int] { reminders ?? (due?.timed == true ? EventForm.minutes(eventStore.todoHome?.defaultReminders ?? []) : []) }

    @MainActor mutating func toggleAlert(_ minutes: Int) {
        reminders = Set(alerts).symmetricDifference([minutes]).sorted()
    }

    private var rule: Repeat? {
        repeats.rule(start: due?.start ?? .now).map { Repeat(rule: String($0.dropFirst("RRULE:".count))) }
    }
}

extension Due {
    init(_ date: Date, timed: Bool) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        self = timed ? .at(date) : .day(calendar.dateComponents([.year, .month, .day], from: date))
    }

    init(_ day: Date, timeOf old: Due?) {
        if let old, old.timed {
            let clock = Calendar.current.dateComponents([.hour, .minute], from: old.start)
            self = .at(Calendar.current.date(bySettingHour: clock.hour!, minute: clock.minute!, second: 0, of: day)!)
        } else {
            self.init(day, timed: false)
        }
    }

    var start: Date { date(in: .current) }

    func matches(_ date: Date, timed: Bool) -> Bool {
        self == Due(date, timed: timed) || !self.timed && Calendar.current.isDate(start, inSameDayAs: date)
    }

    var timed: Bool {
        if case .at = self { true } else { false }
    }

    var text: String { Self.name(start) + (timed ? ", " + EventForm.clock(start) : "") }

    static func name(_ date: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
        return switch days {
        case -1: "Yesterday"
        case 0: "Today"
        case 1: "Tomorrow"
        case 2...6: date.formatted(.dateTime.weekday(.wide))
        default: calendar.isDate(date, equalTo: .now, toGranularity: .year) ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }
}

extension TodoSentence {
    @MainActor var understood: Understood {
        let repeats = todo.repeat == nil ? nil : todo.cadence.text(start: todo.due?.start ?? .now)
        let home = todoStore.category(of: todo)
        let category = home.id == todoStore.category.id || home.id == Todo.inbox ? nil : home.name
        let parts = [todo.due?.text, todo.estimateMinutes.map(Todo.length), repeats, category]
        return Understood(text: text, phrases: phrases, spoken: parts.compactMap(\.self).joined(separator: ", "))
    }

    var guessedDate: String? {
        let named = phrases.contains { text[$0].contains(/\b(today|tonight|tomorrow)\b|\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d|\d\/\d/.ignoresCase()) }
        return named ? nil : todo.due?.text
    }
}

extension Todo {
    var cadence: EventForm.Repeat { EventForm.repeating(self.repeat.map { ["RRULE:" + $0.rule] } ?? [], start: due?.start ?? .now) }

    static func length(_ minutes: Int) -> String { EventForm.length(.now, .now + Double(minutes * 60)) }
}
