#if DEBUG
import Foundation
import Moneta

@MainActor enum TodoFixture {
    static let chosen: (lists: [Category], todos: [Todo]) = switch UserDefaults.standard.string(forKey: "todoData") {
    case "worst": (worstLists, worstTodos)
    case "many": (lists, (1...1200).map { todo("many \($0)", "To-do \($0)", ["listId": lists[$0 % lists.count].id, "due": day($0 % 90 - 30)]) })
    case "one": ([.inbox], [todo("j", "J", [:])])
    case "empty": ([.inbox], [])
    default: (lists, todos)
    }

    private static let worstLists: [Category] = [
        .list(id: Todo.inbox, name: "Benachrichtigungseinstellungen und Verschiedenes", look: Category.Look(tone: "#E8AA25")),
        .list(id: "j", name: "J", look: Category.Look(tone: "#5496EE")),
        .list(id: "fox", name: "👩🏽‍💻 Priya", look: Category.Look(tone: "#42B780", emoji: "🦊")),
        .list(id: "rtl", name: "نور الهدى عبد الرحمن", look: Category.Look(tone: "#D9468A")),
        .list(id: "tag", name: "customer-feedback-from-enterprise-onboarding", look: Category.Look(tone: "#E8AA25")),
    ] + (1...15).map { .list(id: "more \($0)", name: "Client \($0)", look: Category.Look(tone: Category.tones[$0 % Category.tones.count].hex)) }

    private static let worstTodos: [Todo] = [
        todo("email", "bartholomew.fitzgerald@northwind-industries-holdings.example.com", [
            "due": day(-400, hour: 23), "priority": "high", "estimateMinutes": 1439, "repeat": ["kind": "schedule", "rule": "FREQ=MONTHLY;BYDAY=-1FR"],
            "notes": String(repeating: "Ask Đặng Thị Ngọc Hân about https://example.com/workspaces/acme/projects/q3-launch/docs/9f8e7d6c5b4a?tab=comments first. ", count: 16),
        ]),
        todo("markup", "<b>Fix</b> &amp; ship **v12**\nthen tell 王秀英", ["due": day(0, hour: 23)]),
        todo("arabic", "اتصل بأمي غدا الساعة الخامسة", ["listId": "rtl", "due": day(1)]),
        todo("x", "x", ["listId": "j", "estimateMinutes": 1]),
        todo("limit", String(repeating: "Prepare the quarterly review with Aleksandra Wiśniewska-Kowalczyk ", count: 7), ["listId": "tag", "due": day(800)]),
        todo("same", "Call Jo", ["listId": "fox"]),
        todo("same too", "Call Jo", ["listId": "fox"]),
        todo("wrapped", "Senior Product Design Engineer, Platform Infrastructure: crash when the sidebar is resized twice", ["due": day(2)]),
    ] + (1...12).map {
        todo("step \($0)", $0 == 1 ? "Q3 Board Deck — FINAL (revised) v12 [approved by legal].pdf" : "Step \($0)", ["parentId": "email"].merging($0 % 3 == 0 ? ["completedAt": ago(60)] : [:]) { $1 })
    }

    static let lists: [Category] = [
        .inbox,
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
        todo("gifts", "Wrap the gifts", ["listId": "errands"]),
        todo("long", "Ask Aleksandra Wiśniewska-Kowalczyk about the bartholomew.fitzgerald@northwind-industries-holdings.example.com account and the renewal", [
            "listId": "long", "estimateMinutes": 240, "priority": "high", "repeat": ["kind": "schedule", "rule": "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"],
        ]),
        todo("j", "J", [:]),
        todo("today", "Reply to Priya", ["completedAt": ago(60)]),
        todo("old", "Renew passport", ["completedAt": ago(3 * 86_400)]),
        todo("older", "Fix the kitchen tap", ["listId": "home", "completedAt": ago(9 * 86_400)]),
    ]

    static let reminders: [Todo] = [
        todo("parcel", "Pick up the parcel", ["listId": Todo.reminders, "due": day(1)]),
        todo("landlord", "Ask the landlord about the kitchen window and the new keys", ["listId": Todo.reminders]),
        todo("vitamins", "Take vitamins", ["listId": Todo.reminders, "due": day(0), "repeat": ["kind": "schedule", "rule": "FREQ=DAILY"]]),
        todo("passport", "Print the passport photos", ["listId": Todo.reminders, "completedAt": ago(3600)]),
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
        let body = ["id": id, "title": title, "listId": Todo.inbox, "orderKey": ""].merging(fields) { $1 }
        return try! JSONDecoder().decode(Todo.self, from: JSONSerialization.data(withJSONObject: body))
    }
}
#endif
