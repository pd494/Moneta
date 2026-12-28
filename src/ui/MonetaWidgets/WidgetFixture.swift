#if DEBUG
import Moneta
import SwiftUI
import WidgetKit

@MainActor private enum WidgetFixture {
    private static let long = "Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)"

    static let wordy = entry(9, 5, events: [event(long, 9, 10, "#E8AA25"), event("👩🏽‍💻🎂🎉 Jo's birthday 🥳", 10, 11, "#D9468A")],
                             todos: [todo(long, "💼"), todo("🥛🍞🧀", "🛒")])
    static let crowded = entry(8, 0, events: (9...18).map { event("Meeting \($0)", $0, $0 + 1, "#5496EE") } + [holiday], todos: (1...14).map { todo("To-do \($0)", "🏠") })
    static let allDay = entry(12, 0, events: [holiday], todos: [todo("Renew passport", nil)])
    static let evening = entry(20, 0, events: [event("Standup", 33, 34, "#42B780")],
                               todos: [WidgetSnapshot.Todo(id: "late", title: "Send Q4 numbers to Sam", emoji: "💼", due: at(-48))])
    static let finished = entry(20, 0, events: [], todos: [], lastDone: at(0))
    static let signedOut = DayEntry(date: at(12), snapshot: nil)

    private static let holiday = WidgetSnapshot.Event(id: "holiday", title: "Company holiday", start: at(0), end: at(24), allDay: true, color: "#E07A2F")

    private static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(byAdding: .minute, value: hour * 60 + minute, to: Calendar.current.startOfDay(for: .now))!
    }

    private static func event(_ title: String, _ start: Int, _ end: Int, _ color: String) -> WidgetSnapshot.Event {
        WidgetSnapshot.Event(id: title, title: title, start: at(start), end: at(end), color: color)
    }

    private static func todo(_ title: String, _ emoji: String?) -> WidgetSnapshot.Todo {
        WidgetSnapshot.Todo(id: title, title: title, emoji: emoji)
    }

    private static func entry(_ hour: Int, _ minute: Int, events: [WidgetSnapshot.Event], todos: [WidgetSnapshot.Todo], lastDone: Date? = nil) -> DayEntry {
        DayEntry(date: at(hour, minute), snapshot: WidgetSnapshot(events: events, eventsEnd: .distantFuture, todos: todos, lastDone: lastDone))
    }
}

#Preview("Next event", as: .systemSmall) {
    NextEventWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("Next event, Lock Screen", as: .accessoryRectangular) {
    NextEventWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("Next event, inline", as: .accessoryInline) {
    NextEventWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("Today", as: .systemMedium) {
    TodayWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("Today, large", as: .systemLarge) {
    TodayWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("To-dos", as: .systemSmall) {
    TodosWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("To-dos, medium", as: .systemMedium) {
    TodosWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("To-dos, Lock Screen", as: .accessoryRectangular) {
    TodosWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}

#Preview("To-dos, circular", as: .accessoryCircular) {
    TodosWidget()
} timeline: {
    DayEntry.sample
    WidgetFixture.wordy
    WidgetFixture.crowded
    WidgetFixture.allDay
    WidgetFixture.evening
    WidgetFixture.finished
    WidgetFixture.signedOut
}
#endif
