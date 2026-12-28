#if DEBUG
import Foundation
import Moneta

@MainActor enum TodoFixture {
    static let lists: [Category] = [
        .list(id: "work", name: "Work", look: Category.Look(tone: "#5496EE")),
        .list(id: "home", name: "Home", look: Category.Look(tone: "#42B780")),
        .list(id: "errands", name: "Errands", look: Category.Look(tone: "#E8AA25")),
        .list(id: "long", name: "Northwind Industries onboarding", look: Category.Look(tone: "#D9468A")),
    ]

    static let todos: [Todo] = [
        todo("report", "Send Q4 numbers to Sam", ["listId": "work", "due": day(-2), "priority": "high", "estimateMinutes": 45]),
        todo("dentist", "Book the dentist", ["due": day(-1)]),
        todo("review", "Review the launch plan", ["listId": "work", "due": day(0, hour: 17), "estimateMinutes": 30, "priority": "medium", "notes": "Look at the timeline first. https://example.com/plan"]),
        todo("plants", "Water the plants", ["listId": "home", "due": day(0), "repeat": ["kind": "schedule", "rule": "FREQ=DAILY"]]),
        todo("trip", "Plan the Lisbon trip", ["listId": "home", "due": day(3), "estimateMinutes": 90]),
        todo("cake", "Order the birthday cake", ["listId": "home", "parentId": "trip"]),
        todo("hotel", "Pick a hotel near the Alfama viewpoint with a late checkout", ["listId": "home", "parentId": "trip"]),
        todo("flights", "Book flights", ["listId": "home", "parentId": "trip", "completedAt": ago(3600)]),
        todo("taxes", "Collect tax papers", ["due": day(40), "priority": "low"]),
        todo("milk", "Milk, eggs, bread", ["listId": "errands"]),
        todo("long", "Ask Aleksandra Wiśniewska-Kowalczyk about the bartholomew.fitzgerald@northwind-industries-holdings.example.com account and the renewal", [
            "listId": "long", "estimateMinutes": 240, "priority": "high", "repeat": ["kind": "schedule", "rule": "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"],
        ]),
        todo("j", "J", [:]),
        todo("today", "Reply to Priya", ["completedAt": ago(60)]),
        todo("old", "Renew passport", ["completedAt": ago(3 * 86_400)]),
        todo("older", "Fix the kitchen tap", ["listId": "home", "completedAt": ago(9 * 86_400)]),
    ]

    private static func ago(_ seconds: Double) -> Double { Date.now.addingTimeInterval(-seconds).timeIntervalSinceReferenceDate }

    private static func day(_ days: Int, hour: Int? = nil) -> [String: Any] {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: .now))!
        if let hour { return ["at": calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!.timeIntervalSinceReferenceDate] }
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return ["day": String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)]
    }

    private static func todo(_ id: String, _ title: String, _ fields: [String: Any]) -> Todo {
        let body = ["id": id, "title": title, "listId": "inbox", "orderKey": ""].merging(fields) { $1 }
        return try! JSONDecoder().decode(Todo.self, from: JSONSerialization.data(withJSONObject: body))
    }
}
#endif
