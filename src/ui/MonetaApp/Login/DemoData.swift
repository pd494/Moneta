import Foundation
import Moneta

@MainActor enum DemoData {
    static let accounts: [Account] = decoded([["id": account, "kind": "google", "email": email, "status": "active"]])
    static let lists: [Category] = [
        .inbox,
        .list(id: "work", name: "Work", look: Category.Look(tone: "#5496EE")),
        .list(id: "home", name: "Home", look: Category.Look(tone: "#42B780")),
        .list(id: "errands", name: "Errands", look: Category.Look(tone: "#E8AA25")),
    ]

    private static let account = "demo"
    private static let email = "alex@example.com"
    private static let weekly = ["RRULE:FREQ=WEEKLY"]
    private static let me: [String: Any] = ["email": email, "self": true, "organizer": true, "responseStatus": "accepted"]

    static var calendars: LoadedCalendars {
        var loaded = LoadedCalendars()
        for (calendar, events) in Dictionary(grouping: events, by: { $0["calendar"] as! String }) {
            loaded.add(.events(decoded(events), calendar: calendar, account: account))
        }
        loaded.add(.calendars(decoded([
            ["id": email, "summary": email, "primary": true, "selected": true, "accessRole": "owner", "backgroundColor": "#6F63D9",
             "defaultReminders": [["method": "popup", "minutes": 10]]],
            ["id": "free", "summary": "Free time", "selected": true, "accessRole": "owner", "backgroundColor": "#42B780"],
            ["id": "family", "summary": "Family", "selected": true, "accessRole": "writer", "backgroundColor": "#E8AA25"],
        ]), account: account))
        return loaded
    }

    static var todos: [Todo] {
        decoded([
            todo("numbers", "Send the numbers to Sam", ["listId": "work", "due": due(0, hour: 17), "estimateMinutes": 30, "priority": "high"]),
            todo("plan", "Review the launch plan", ["listId": "work", "due": due(1), "estimateMinutes": 45, "notes": "Look at the timeline first."]),
            todo("plants", "Water the plants", ["listId": "home", "due": due(0), "repeat": ["kind": "schedule", "rule": "FREQ=DAILY"]]),
            todo("trip", "Plan the Lisbon trip", ["listId": "home", "due": due(3), "estimateMinutes": 90]),
            todo("flights", "Book flights", ["listId": "home", "parentId": "trip", "completedAt": Date.now.timeIntervalSinceReferenceDate - 3600]),
            todo("hotel", "Pick a hotel", ["listId": "home", "parentId": "trip"]),
            todo("milk", "Milk, eggs, bread", ["listId": "errands"]),
            todo("gift", "Wrap Jo's present", ["listId": "errands", "due": due(2)]),
            todo("dentist", "Book the dentist", [:]),
            todo("reply", "Reply to Priya", ["completedAt": Date.now.timeIntervalSinceReferenceDate - 60]),
        ])
    }

    private static var events: [[String: Any]] {
        [
            event("standup", "Standup", day: 0, hour: 9, hours: 0.5, ["recurrence": ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"], "attendees": [me, person("Sam"), person("Priya")]]),
            event("review", "Design review", day: 1, hour: 13, hours: 1.5, ["recurrence": weekly, "location": "Studio B", "attendees": [me, person("Jo"), person("Priya", "tentative")]]),
            event("catch-up", "Catch up with Jo", day: 2, hour: 11, hours: 1, [
                "recurrence": weekly, "description": "Talk about the trip and the launch.",
                "organizer": person("Jo"), "attendees": [person("Jo"), ["email": email, "self": true, "responseStatus": "needsAction"]],
            ]),
            event("focus", "Focus", day: 3, hour: 13, hours: 3, ["recurrence": weekly]),
            event("lunch", "Lunch with Sam", day: 4, hour: 12, hours: 1, ["recurrence": weekly, "calendar": "free"]),
            event("gym", "Gym", day: 0, hour: 18, hours: 1, ["recurrence": ["RRULE:FREQ=WEEKLY;BYDAY=MO,WE"], "calendar": "free"]),
            event("piano", "Piano", day: 5, hour: 10, hours: 1, ["recurrence": weekly, "calendar": "family"]),
            event("dinner", "Family dinner", day: 6, hour: 18, hours: 2, ["recurrence": weekly, "calendar": "family"]),
            event("birthday", "Jo's birthday", day: 0, hour: 0, hours: 0, ["calendar": "family", "start": ["date": dayText(4)], "end": ["date": dayText(5)]]),
        ]
    }

    private static func person(_ name: String, _ reply: String = "accepted") -> [String: Any] {
        ["email": "\(name.lowercased())@example.com", "displayName": name, "responseStatus": reply]
    }

    private static func event(_ id: String, _ title: String, day: Int, hour: Int, hours: Double, _ details: [String: Any]) -> [String: Any] {
        let calendar = Calendar.current, zone = TimeZone.current.identifier
        let monday = Calendar(identifier: .iso8601).dateInterval(of: .weekOfYear, for: .now)!.start
        let first = calendar.date(byAdding: .day, value: day - 28, to: monday)!
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: first)!.timeIntervalSinceReferenceDate
        let event: [String: Any] = [
            "id": id, "summary": title, "account": account, "calendar": email, "organizer": me,
            "start": ["dateTime": start, "timeZone": zone], "end": ["dateTime": start + hours * 3600, "timeZone": zone],
        ]
        return event.merging(details) { $1 }
    }

    private static func todo(_ id: String, _ title: String, _ fields: [String: Any]) -> [String: Any] {
        ["id": id, "title": title, "listId": Todo.inbox, "orderKey": ""].merging(fields) { $1 }
    }

    static func due(_ days: Int, hour: Int? = nil) -> [String: Any] {
        guard let hour else { return ["day": dayText(days)] }
        return ["at": Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: daysFromNow(days))!.timeIntervalSinceReferenceDate]
    }

    private static func daysFromNow(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: .now)! }

    private static func dayText(_ days: Int) -> String {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: daysFromNow(days))
        return String(format: "%04d-%02d-%02d", day.year!, day.month!, day.day!)
    }
}

func decoded<Item: Decodable>(_ items: [[String: Any]]) -> [Item] {
    try! JSONDecoder().decode([Item].self, from: JSONSerialization.data(withJSONObject: items))
}
