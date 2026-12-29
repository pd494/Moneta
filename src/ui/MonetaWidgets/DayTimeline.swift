import Foundation
import Moneta
import WidgetKit

struct DayEntry: TimelineEntry {
    let date: Date
    let day: WidgetDay?

    init(date: Date, snapshot: WidgetSnapshot?) {
        self.date = date
        day = snapshot?.day(at: date, in: .current)
    }

    var planned: WidgetDay? { day?.knowsEvents == true ? day : nil }
    var listed: WidgetDay? { day?.knowsTodos == true ? day : nil }
}

struct DayTimeline: TimelineProvider {
    private static let step: TimeInterval = 1800

    func placeholder(in context: Context) -> DayEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        let snapshot = Self.saved()
        completion(snapshot == nil && context.isPreview ? .sample : DayEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date.now
        guard let snapshot = Self.saved() else {
            return completion(Timeline(entries: [DayEntry(date: now, snapshot: nil)], policy: .never))
        }
        let steps = stride(from: Self.step, to: WidgetDay.reach, by: Self.step).map { now + $0 }
        let entries = Set(snapshot.changes(from: now, in: .current) + steps).sorted().map { DayEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(Calendar.current.dateInterval(of: .day, for: now)!.end)))
    }

    private static func saved() -> WidgetSnapshot? {
        let snapshot = WidgetSnapshot.saved()
        TimeZone.use(snapshot?.zone)
        return snapshot
    }
}

extension DayEntry {
    static var sample: DayEntry {
        func at(_ hour: Int, _ minute: Int = 0) -> Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now)! }
        return DayEntry(date: at(9, 41), snapshot: WidgetSnapshot(
            events: [
                WidgetSnapshot.Event(id: "review", title: "Design review", start: at(10), end: at(10, 45), color: "#6F63D9"),
                WidgetSnapshot.Event(id: "lunch", title: "Lunch with Maya", start: at(12, 30), end: at(13, 30), color: "#E8AA25"),
                WidgetSnapshot.Event(id: "run", title: "Evening run", start: at(18), end: at(19), color: "#42B780"),
            ],
            eventsEnd: .distantFuture,
            todos: [
                WidgetSnapshot.Todo(id: "flights", title: "Book flights", color: "#5496EE", time: at(16)),
                WidgetSnapshot.Todo(id: "milk", title: "Buy oat milk", color: "#E8AA25"),
                WidgetSnapshot.Todo(id: "mom", title: "Call mom", color: "#D9468A"),
            ]))
    }
}
