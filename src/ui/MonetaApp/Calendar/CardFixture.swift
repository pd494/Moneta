#if DEBUG
import Foundation
import Moneta

enum CardFixture {
    private static let several = UserDefaults.standard.string(forKey: "calendarData") == "accounts"

    static var accounts: [Account] {
        let accounts = [("me", "me@example.com", "active"), ("job", "aleksandra.wisniewska@northwind-industries.example.com", "active"), ("school", "sam@school.example.com", "needsReauth")]
        let json = accounts.prefix(several ? 3 : 1).map { ["id": $0, "kind": "google", "email": $1, "status": $2] }
        let linked = [("github", "example"), ("linear", "me@example.com")].map { ["id": $0, "kind": $0, "email": $1, "status": "active"] }
        return try! JSONDecoder().decode([Account].self, from: JSONSerialization.data(withJSONObject: json + (IssueFixture.on ? linked : [])))
    }

    private static var job: [[String: Any]] {
        [
            ["id": "job", "account": "job", "summary": "aleksandra.wisniewska@northwind-industries.example.com", "primary": true, "selected": true, "accessRole": "owner",
             "backgroundColor": "#5496EE"],
            ["id": "launch", "account": "job", "summary": "Launch plan", "selected": true, "accessRole": "writer", "backgroundColor": "#42B780"],
            ["id": "oncall", "account": "job", "summary": "On call", "selected": false, "accessRole": "reader", "backgroundColor": "#E8AA25"],
        ]
    }

    static var calendars: [[String: Any]] {
        (several ? job : []) + [
            ["id": "fixture", "summary": "me@example.com", "primary": true, "selected": true, "accessRole": "owner", "backgroundColor": "#6F63D9",
             "defaultReminders": [["method": "popup", "minutes": 10]]],
            ["id": "shared", "summary": "Aleksandra Wiśniewska-Kowalczyk / Northwind Industries Holdings leadership", "selected": true, "accessRole": "writer",
             "backgroundColor": "#42B780"],
            ["id": "j", "summary": "J", "selected": true, "accessRole": "owner", "backgroundColor": "#E8AA25"],
            ["id": "holidays", "summary": "Holidays in United States", "selected": true, "accessRole": "reader", "backgroundColor": "#D9468A"],
        ]
    }

    static var events: [[String: Any]] {
        [
            event("long", "Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)", day: 28, [
                "location": "Benachrichtigungseinstellungen Conference Center, 1284 North Michigan Avenue Suite 4500, Chicago, IL 60611, United States",
                "description": String(repeating: "Bring the signed budget, the hiring plan and last quarter's numbers. ", count: 30),
                "attendees": crowd, "hangoutLink": "https://meet.google.com/abc-defg-hij", "colorId": "4", "visibility": "confidential",
                "reminders": ["useDefault": false, "overrides": [0, 10, 60, 1440, 10080].map { ["method": "popup", "minutes": $0] }],
            ]),
            event("short", "J", day: 29, [
                "location": "X", "description": "k", "attendees": [me, person("a@b.co", nil, "needsAction")],
                "reminders": ["useDefault": false, "overrides": []],
            ]),
            event("empty", "", day: 30, ["reminders": ["useDefault": false, "overrides": []]]),
            event("viewOnly", "اجتماع مراجعة الميزانية السنوية", day: 31, [
                "calendar": "holidays", "location": "https://example.com/workspaces/acme/projects/q3-launch/docs/9f8e7d6c5b4a?tab=comments&filter=unresolved",
                "description": "<p>Line one</p><b>Line two</b> &amp; <script>alert(1)</script><br>https://example.com/a/very/long/path/to/the/agenda?id=12345678\n**bold**\nLine five\nLine six\nLine seven",
                "attendees": crowd, "transparency": "transparent",
            ]),
            event("repeating", "Họp đánh giá ngân sách hằng năm Đặng Thị Ngọc Hân", day: 32, [
                "calendar": "shared", "location": "王秀英の会議室", "recurrence": ["RRULE:FREQ=WEEKLY;INTERVAL=12;BYDAY=MO,TU,WE,TH,FR,SA"],
                "attendees": Array(crowd.prefix(3)), "visibility": "private",
            ]),
            event("address", "bartholomew.fitzgerald@northwind-industries-holdings.example.com", day: 33, hours: 26, [
                "location": "bartholomew.fitzgerald.meeting.room@northwind-industries-holdings.example.com", "description": "first.last+billing-notifications@example.com",
            ]),
            event("invite", "Design review", day: 24, [
                "organizer": person("jo@example.com", "Jo", "accepted"), "attendees": invited, "location": "Studio B",
            ]),
            event("weeklyInvite", "Weekly sync", day: 23, [
                "organizer": person("jo@example.com", "Jo", "accepted"), "attendees": invited, "recurrence": ["RRULE:FREQ=WEEKLY"],
            ]),
            event("launch", "Launch review", day: 28, hours: 1, ["calendar": several ? "launch" : "j"]),
            event("emoji", "👩🏽‍💻🎂🎉 Jo's birthday 🥳", day: 34, [
                "calendar": "j", "start": ["date": "2027-01-03"], "end": ["date": "2027-01-17"], "recurrence": ["RRULE:FREQ=YEARLY"],
            ]),
        ]
    }

    private static var me: [String: Any] { ["email": "me@example.com", "self": true, "organizer": true, "responseStatus": "accepted"] }

    private static var invited: [[String: Any]] {
        [
            person("jo@example.com", "Jo", "accepted"),
            ["email": "me@example.com", "self": true, "responseStatus": "needsAction"],
            person("priya@example.com", "Priya", "tentative"),
        ]
    }

    private static var crowd: [[String: Any]] {
        [
            me,
            person("bartholomew.fitzgerald@northwind-industries-holdings.example.com", nil, "accepted"),
            person("aleksandra@example.com", "Aleksandra Wiśniewska-Kowalczyk", "declined"),
            person("jo@example.com", "Jo", "tentative"),
            person("j@example.com", "J", "needsAction"),
            person("wang@example.com", "王秀英", "accepted"),
            person("nour@example.com", "نور الهدى عبد الرحمن", "needsAction"),
            person("priya@example.com", "👩🏽‍💻 Priya", "accepted"),
            person("sam@example.com", "  Sam   Lee ", "accepted"),
            person("maria@example.com", "María José de la Cruz y Fernández", "declined"),
            person("dana@example.com", "dana", "tentative"),
            person("chris@example.com", "Christopher Alexander Montgomery III", "needsAction"),
        ]
    }

    private static func person(_ email: String, _ name: String?, _ reply: String) -> [String: Any] {
        var person: [String: Any] = ["email": email, "responseStatus": reply]
        person["displayName"] = name
        return person
    }

    private static func event(_ id: String, _ title: String, day: Int, hours: Double = 2, _ details: [String: Any]) -> [String: Any] {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 9))!
        let event: [String: Any] = [
            "id": id, "summary": title, "calendar": "fixture", "organizer": me,
            "start": ["dateTime": start.timeIntervalSinceReferenceDate, "timeZone": TimeZone.current.identifier],
            "end": ["dateTime": (start + hours * 3600).timeIntervalSinceReferenceDate, "timeZone": TimeZone.current.identifier],
        ]
        return event.merging(details) { $1 }
    }
}
#endif
