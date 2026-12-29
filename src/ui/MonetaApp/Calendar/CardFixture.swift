#if DEBUG
import Foundation
import Moneta

enum CardFixture {
    private static let data = UserDefaults.standard.string(forKey: "calendarData")
    private static let several = data == "accounts"

    static var accounts: [Account] {
        if data == "none" { return decoded([["id": "apple", "kind": "apple", "email": "", "status": "active"]] + IssueFixture.accounts) }
        let accounts = [("me", "me@example.com", "active"), ("job", "aleksandra.wisniewska@northwind-industries.example.com", "active"), ("school", "sam@school.example.com", "needsReauth")]
        let json = accounts.prefix(several ? 3 : 1).map { ["id": $0, "kind": $0 == "school" ? "microsoft" : "google", "email": $1, "status": $2] }
        return decoded(json + IssueFixture.accounts)
    }

    private static func decoded(_ accounts: [[String: String]]) -> [Account] {
        try! JSONDecoder().decode([Account].self, from: JSONSerialization.data(withJSONObject: accounts))
    }

    private static var job: [[String: Any]] {
        [
            ["id": "aleksandra.wisniewska@northwind-industries.example.com", "account": "job", "summary": "aleksandra.wisniewska@northwind-industries.example.com", "primary": true, "selected": true, "accessRole": "owner",
             "backgroundColor": "#5496EE"],
            ["id": "launch", "account": "job", "summary": "Launch plan", "selected": true, "accessRole": "writer", "backgroundColor": "#42B780"],
            ["id": "oncall", "account": "job", "summary": "On call", "selected": false, "accessRole": "reader", "backgroundColor": "#E8AA25"],
            ["id": "classes", "account": "school", "summary": "Classes", "selected": true, "accessRole": "owner", "backgroundColor": "#4ECDC4"],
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
                "attachments": [["fileUrl": "https://docs.google.com/document/d/1", "title": "Q4 review, hiring plan and signed budget for the board"], ["fileUrl": "https://drive.google.com/file/d/2"]],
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
            event("ending", "Physio", day: 25, hours: 1, ["recurrence": ["RRULE:FREQ=WEEKLY;UNTIL=20270320T045959Z;BYDAY=FR"]]),
            event("monthly", "Book club", day: 25, ["recurrence": ["RRULE:FREQ=MONTHLY;COUNT=10;BYDAY=-1FR"]]),
            event("tokyo", "Call with the Tokyo office", day: 24, hours: 1, from: "Asia/Tokyo", ["recurrence": ["RRULE:FREQ=WEEKLY"]]),
            event("flight", "Flight to Buenos Aires", day: 26, hours: 10, from: "America/New_York", to: "America/Argentina/Buenos_Aires", [:]),
            event("address", "bartholomew.fitzgerald@northwind-industries-holdings.example.com", day: 33, hours: 26, [
                "location": "bartholomew.fitzgerald.meeting.room@northwind-industries-holdings.example.com", "description": "first.last+billing-notifications@example.com",
            ]),
            event("invite", "Design review", day: 24, [
                "organizer": person("jo@example.com", "Jo", "accepted"), "attendees": invited, "location": "Studio B",
            ]),
            event("weeklyInvite", "Weekly sync", day: 23, [
                "organizer": person("jo@example.com", "Jo", "accepted"), "attendees": answered, "visibility": "private", "recurrence": ["RRULE:FREQ=WEEKLY"],
            ]),
            event("launch", "Launch review", day: 28, hours: 1, ["calendar": several ? "launch" : "j"]),
            event("emoji", "👩🏽‍💻🎂🎉 Jo's birthday 🥳", day: 34, [
                "calendar": "j", "start": ["date": "2027-01-03"], "end": ["date": "2027-01-17"], "recurrence": ["RRULE:FREQ=YEARLY"],
            ]),
        ]
    }

    static var week: [[String: Any]] {
        let weekly = ["RRULE:FREQ=WEEKLY"], fortnightly = ["RRULE:FREQ=WEEKLY;INTERVAL=2"]
        return [
            event("w-standup", "Standup", day: 1, hours: 0.5, ["attendees": Array(crowd.prefix(5)), "recurrence": ["RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"]]),
            event("w-jo", "Jo 1:1", day: 1, hour: 11, hours: 1, ["attendees": [me, person("jo@example.com", "Jo", "accepted")], "recurrence": weekly]),
            event("w-review", "Design review", day: 2, hour: 13, hours: 1.5, ["attendees": crowd, "recurrence": weekly, "color": "#E07A2F", "colorId": "6"]),
            event("w-client", "Northwind quarterly review", day: 3, hour: 10, hours: 3, ["attendees": Array(crowd.prefix(6)), "recurrence": fortnightly, "color": "#D50000", "colorId": "11"]),
            event("w-focus", "Focus", day: 4, hour: 13, hours: 3, ["eventType": "focusTime", "recurrence": weekly, "color": "#5496EE", "colorId": "9"]),
            event("w-gym", "Gym", day: 3, hour: 18, hours: 1, ["calendar": "j", "recurrence": weekly]),
            event("w-piano", "Piano", day: 5, hour: 10, hours: 0.75, ["calendar": "j", "recurrence": weekly, "color": "#42B780", "colorId": "10"]),
            event("w-dinner", "Dinner", day: 5, hour: 19, hours: 2, ["calendar": "j", "recurrence": weekly, "color": "#D9468A", "colorId": "4"]),
        ]
    }

    static var sharing: [AclRule] {
        [
            AclRule(email: "me@example.com", role: .owner),
            AclRule(email: "bartholomew.fitzgerald@northwind-industries-holdings.example.com", role: .writer),
            AclRule(email: "aleksandra@example.com", role: .reader),
            AclRule(email: "jo@example.com", role: .freeBusyReader),
        ]
    }

    static func availability(of guests: [String], in range: DateInterval) -> GuestAvailability {
        let unseen: Set = ["j@example.com", "priya@example.com"]
        let meetings = ["sam@example.com": [(9, 10), (14, 15)], "jo@example.com": [(9, 10), (13, 14)]]
        let calendar = Calendar.current
        let days = (0..<calendar.dateComponents([.day], from: range.start, to: range.end).day!).map { calendar.date(byAdding: .day, value: $0, to: range.start)! }
        let busy = Dictionary(uniqueKeysWithValues: guests.filter { !unseen.contains($0) }.map { guest in
            (guest, days.flatMap { day in
                (meetings[guest] ?? [(12, 13)]).map { from, to in
                    DateInterval(start: calendar.date(bySettingHour: from, minute: 0, second: 0, of: day)!, end: calendar.date(bySettingHour: to, minute: 0, second: 0, of: day)!)
                }
            })
        })
        return GuestAvailability(of: guests, in: range, busy: busy)
    }

    private static var me: [String: Any] { ["email": "me@example.com", "self": true, "organizer": true, "responseStatus": "accepted"] }

    private static var invited: [[String: Any]] {
        [
            person("jo@example.com", "Jo", "accepted"),
            ["email": "me@example.com", "self": true, "responseStatus": "needsAction"],
            person("priya@example.com", "Priya", "tentative").merging(["comment": "I might be ten minutes late, please start without me and I'll catch up."]) { $1 },
        ]
    }

    private static var answered: [[String: Any]] {
        invited.map { guest in
            guard guest["self"] as? Bool == true else { return guest }
            let note = "I'm on the train until 9:15, so I'll join from my phone and move to the room when I arrive. Please go through the hiring plan first. "
            return guest.merging(["responseStatus": "tentative", "comment": note + note]) { $1 }
        }
    }

    private static var crowd: [[String: Any]] {
        [
            me,
            person("bartholomew.fitzgerald@northwind-industries-holdings.example.com", nil, "accepted"),
            person("aleksandra@example.com", "Aleksandra Wiśniewska-Kowalczyk", "declined").merging(["optional": true]) { $1 },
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

    private static func event(_ id: String, _ title: String, day: Int, hour: Int = 9, hours: Double = 2, from zone: String = TimeZone.current.identifier, to endZone: String? = nil, _ details: [String: Any]) -> [String: Any] {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
        let event: [String: Any] = [
            "id": id, "summary": title, "calendar": "fixture", "organizer": me,
            "start": ["dateTime": start.timeIntervalSinceReferenceDate, "timeZone": zone],
            "end": ["dateTime": (start + hours * 3600).timeIntervalSinceReferenceDate, "timeZone": endZone ?? zone],
        ]
        return event.merging(details) { $1 }
    }
}
#endif
