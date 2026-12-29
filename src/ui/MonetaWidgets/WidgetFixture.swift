#if DEBUG
import Moneta
import SwiftUI
import WidgetKit

private struct FixtureTimeline: TimelineProvider {
    private static let long = "Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)"

    private static let wordy = entry(9, 5, events: [event(long, 9, 10, "#E8AA25"), event("👩🏽‍💻🎂🎉 Jo's birthday 🥳", 10, 11, "#D9468A")],
                             todos: [todo(long, "#5496EE"), todo("🥛🍞🧀", "#E8AA25")])
    private static let crowded = entry(8, 0, events: (9...18).map { event("Meeting \($0)", $0, $0 + 1, "#5496EE") } + [holiday], todos: (1...14).map { todo("To-do \($0)", "#42B780") })
    private static let allDay = entry(12, 0, events: [holiday], todos: [todo("Renew passport", nil)])
    private static let evening = entry(20, 0, events: [event("Standup", 33, 34, "#42B780")],
                               todos: [WidgetSnapshot.Todo(id: "late", title: "Send Q4 numbers to Sam", color: "#5496EE", due: at(-48))])
    private static let finished = entry(20, 1, events: [], todos: [], lastDone: at(0))
    private static let signedOut = DayEntry(date: at(12, 1), snapshot: nil)

    func placeholder(in context: Context) -> DayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) { completion(.sample) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        completion(Timeline(entries: [Self.crowded, Self.wordy, .sample, Self.allDay, Self.signedOut, Self.evening, Self.finished], policy: .never))
    }

    private static let holiday = WidgetSnapshot.Event(id: "holiday", title: "Company holiday", start: at(0), end: at(24), allDay: true, color: "#E07A2F")

    private static func at(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(byAdding: .minute, value: hour * 60 + minute, to: Calendar.current.startOfDay(for: .now))!
    }

    private static func event(_ title: String, _ start: Int, _ end: Int, _ color: String) -> WidgetSnapshot.Event {
        WidgetSnapshot.Event(id: title, title: title, start: at(start), end: at(end), color: color)
    }

    private static func todo(_ title: String, _ color: String?) -> WidgetSnapshot.Todo {
        WidgetSnapshot.Todo(id: title, title: title, color: color)
    }

    private static func entry(_ hour: Int, _ minute: Int, events: [WidgetSnapshot.Event], todos: [WidgetSnapshot.Todo], lastDone: Date? = nil) -> DayEntry {
        DayEntry(date: at(hour, minute), snapshot: WidgetSnapshot(events: events, eventsEnd: .distantFuture, todos: todos, lastDone: lastDone))
    }
}

#Preview("Next event", as: .systemSmall, widget: { NextEventWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("Next event, Lock Screen", as: .accessoryRectangular, widget: { NextEventWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("Next event, inline", as: .accessoryInline, widget: { NextEventWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("Today", as: .systemMedium, widget: { TodayWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("Today, large", as: .systemLarge, widget: { TodayWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("To-dos", as: .systemSmall, widget: { TodosWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("To-dos, medium", as: .systemMedium, widget: { TodosWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("To-dos, Lock Screen", as: .accessoryRectangular, widget: { TodosWidget() }, timelineProvider: { FixtureTimeline() })
#Preview("To-dos, circular", as: .accessoryCircular, widget: { TodosWidget() }, timelineProvider: { FixtureTimeline() })
#endif
