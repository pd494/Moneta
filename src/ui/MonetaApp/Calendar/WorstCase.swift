#if DEBUG
import Foundation
import Moneta

func fixtureCalendars(_ data: String) -> LoadedCalendars {
    if data == "none" { return LoadedCalendars() }
    if ["card", "accounts"].contains(data) { return loadedCalendars(CardFixture.calendars, CardFixture.events) }
    if data == "week" { return loadedCalendars(CardFixture.calendars, CardFixture.week) }
    let sunday = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 4))!
    let (timed, allDay): ([Int: [(String, Double, Double, String)]], [[String: Any]]) = switch data {
    case "empty": ([:], [])
    case "one": ([4: [("Team sync", 10, 1, blue)]], [])
    case "busy": (busyWeek, [conference, planned("gifts", "Wrap the gifts", at: 18), planned("plants", "Water the plants", at: 19)])
    case "heavy": (heavyWeek, [conference])
    case "breaks": (breakWeek, breakAllDay)
    default: (worstCase, [
        ["id": "birthday", "summary": "🎂 Jo's birthday", "color": yellow, "recurrence": ["RRULE:FREQ=YEARLY"],
         "start": ["date": "2026-12-16"], "end": ["date": "2026-12-17"]],
        ["id": "trip", "summary": "Lisbon offsite", "color": green, "recurrence": ["RRULE:FREQ=MONTHLY;BYDAY=2TH"],
         "start": ["date": "2026-01-08"], "end": ["date": "2026-01-11"]],
        ["id": "oncall", "summary": "On call for the payments platform rotation", "color": blue,
         "recurrence": ["RRULE:FREQ=WEEKLY"],
         "start": ["date": "2026-12-14"], "end": ["date": "2026-12-19"]],
        ["id": "holiday", "summary": "Holiday party", "color": green,
         "recurrence": ["RRULE:FREQ=WEEKLY"],
         "start": ["date": "2026-12-16"], "end": ["date": "2026-12-17"]],
    ])
    }
    var items = allDay + (data == "empty" ? [] : oneOffs)
    for (weekday, rows) in timed {
        for (index, (title, hour, length, color)) in rows.enumerated() {
            let start = sunday.addingTimeInterval(Double(weekday - 1) * 86_400 + hour * 3600)
            items.append([
                "id": "w\(weekday)i\(index)", "summary": title, "color": color, "recurrence": ["RRULE:FREQ=WEEKLY"],
                "start": ["dateTime": start.timeIntervalSinceReferenceDate, "timeZone": TimeZone.current.identifier],
                "end": ["dateTime": start.timeIntervalSinceReferenceDate + length * 3600, "timeZone": TimeZone.current.identifier],
            ])
        }
    }
    return loadedCalendars(
        [["id": "fixture", "summary": "Fixture", "selected": true, "accessRole": "owner"]],
        items.map { $0.merging(["calendar": "fixture"]) { $1 } })
}

private func loadedCalendars(_ calendars: [[String: Any]], _ events: [[String: Any]]) -> LoadedCalendars {
    var loaded = LoadedCalendars()
    let entries: [CalendarListEntry] = decoded(calendars.map { $0.merging(["account": "me"]) { mine, _ in mine } })
    let accounts = Dictionary(entries.map { ($0.id, $0.account) }) { $1 }
    for account in ["me", "job", "school"] { loaded.add(.calendars(entries.filter { $0.account == account }, account: account)) }
    for (calendar, events) in Dictionary(grouping: events, by: { $0["calendar"] as? String ?? "" }) {
        let account = accounts[calendar] ?? nil
        loaded.add(.events(decoded(events.map { $0.merging(["account": account ?? "me"]) { $1 } }), calendar: calendar, account: account))
    }
    return loaded
}

private func decoded<Item: Decodable>(_ items: [[String: Any]]) -> [Item] {
    try! JSONDecoder().decode([Item].self, from: JSONSerialization.data(withJSONObject: items))
}

private let blue = "#5496EE"
private let yellow = "#E8AA25"
private let green = "#42B780"
private let purple = "#9A84F0"

private var oneOffs: [[String: Any]] {
    [("dentist", "Dentist", 15, 11.0, 1.0, yellow), ("coffee", "Coffee with Sam", 16, 15.5, 0.5, green)].map { id, title, day, hour, length, color in
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day))!.addingTimeInterval(hour * 3600)
        return [
            "id": id, "summary": title, "color": color,
            "start": ["dateTime": start.timeIntervalSinceReferenceDate, "timeZone": TimeZone.current.identifier],
            "end": ["dateTime": start.timeIntervalSinceReferenceDate + length * 3600, "timeZone": TimeZone.current.identifier],
        ]
    }
}

private func planned(_ todo: String, _ title: String, at hour: Double) -> [String: Any] {
    let start = Calendar.current.startOfDay(for: .now).timeIntervalSinceReferenceDate + hour * 3600
    return ["id": "planned \(todo)", "summary": title, "color": purple, "extendedProperties": ["shared": ["monetaTodo": todo]],
            "start": ["dateTime": start, "timeZone": TimeZone.current.identifier], "end": ["dateTime": start + 1800, "timeZone": TimeZone.current.identifier]]
}

private var conference: [String: Any] {
    ["id": "conference", "summary": "Conference", "color": green, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-07"], "end": ["date": "2026-01-10"]]
}

private let heavyWeek: [Int: [(String, Double, Double, String)]] = Dictionary(uniqueKeysWithValues: (1...7).map { weekday in
    let rows: [(String, Double, Double, String)] = (0..<8).map { index in
        (["Standup", "Design review", "Sync", "1:1"][index % 4], 8 + Double(index), index % 3 == 0 ? 0.5 : 1, [blue, yellow, green][index % 3])
    }
    return (weekday, rows)
})

private let busyWeek: [Int: [(String, Double, Double, String)]] = [
    2: [("Standup", 9, 0.5, blue), ("Recruiting sync", 9, 0.5, green), ("Office hours", 9, 0.5, yellow), ("Planning", 14, 1, blue)],
    3: [("Workshop", 8, 5.5, green), ("Standup", 9, 0.5, blue), ("1:1", 14, 0.5, yellow)],
    4: [("Standup", 9, 0.5, blue), ("Design crit", 9, 0.5, yellow), ("Lunch", 12, 1, green)],
    5: [("Standup", 9, 0.5, blue), ("Customer call", 15, 0.5, green), ("Hiring debrief", 15, 0.5, yellow)],
    6: [("Standup", 9, 0.5, blue), ("Demo", 16, 1, green)],
]

private var breakAllDay: [[String: Any]] {
    [
        ["id": "b-trip", "summary": "Lisbon offsite with the payments platform team", "color": green, "recurrence": ["RRULE:FREQ=WEEKLY"],
         "start": ["date": "2026-01-05"], "end": ["date": "2026-01-08"]],
        ["id": "b-pto", "summary": "PTO", "color": yellow, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-06"], "end": ["date": "2026-01-07"]],
        ["id": "b-oncall", "summary": "On call", "color": blue, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-06"], "end": ["date": "2026-01-10"]],
        ["id": "b-bday", "summary": "🎂🎉 Jo's birthday 🥳", "color": yellow, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-06"], "end": ["date": "2026-01-07"]],
        ["id": "b-jp", "summary": "年末年始休業のお知らせ", "color": green, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-06"], "end": ["date": "2026-01-07"]],
        ["id": "b-mail", "summary": "bartholomew.fitzgerald@northwind-industries-holdings.example.com", "color": blue, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-06"], "end": ["date": "2026-01-07"]],
        ["id": "b-sun", "summary": "Farmers market", "color": green, "recurrence": ["RRULE:FREQ=WEEKLY"], "start": ["date": "2026-01-04"], "end": ["date": "2026-01-05"]],
    ]
}

private let breakWeek: [Int: [(String, Double, Double, String)]] = [
    1: [("Brunch with Aleksandra Wiśniewska-Kowalczyk", 11, 1.5, yellow)],
    2: [
        ("Standup", 10, 0.25, purple), ("Focus block", 10, 2, blue),
        ("Design review", 14, 1, blue), ("Hiring sync", 14.25, 1, green), ("Budget", 14.5, 1, yellow),
        ("Late night deploy", 23, 3, blue),
    ],
    3: [
        ("Standup", 9, 0.5, blue), ("Recruiting sync", 9, 1, green), ("Office hours", 9, 2, yellow), ("1:1 Jo", 9, 0.25, blue), ("Vendor call", 9.25, 0.75, green),
        ("All-hands", 13, 3, blue), ("Interview: Bartholomew Fitzgerald", 14, 1, yellow), ("Coffee", 15, 0.5, green), ("Wrap-up", 15.25, 0.25, blue),
    ],
    4: (0..<8).map { index in
        (["Standup", "Design crit", "1:1", "Sync", "Review", "Planning", "Retro", "Demo"][index], 10, 1, [blue, yellow, green][index % 3])
    },
    5: [
        ("Ping", 9, 5.0 / 60, blue), ("Check-in", 9.0833, 0.25, green), ("Quick call", 11, 5.0 / 60, yellow), ("Huddle", 12, 0.25, blue),
        ("Stand", 12.25, 0.25, green), ("Red-eye flight SFO → JFK", 22, 4, yellow),
    ],
    6: [
        ("Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)", 8, 1, green),
        ("bartholomew.fitzgerald@northwind-industries-holdings.example.com", 9, 0.5, blue),
        ("🎉🎉🎉🥳 Launch party 🚀🚀", 9.5, 0.5, yellow),
        ("اجتماع مراجعة الميزانية السنوية", 10, 0.5, green),
        ("ประชุมทบทวนงบประมาณประจำปี", 10.5, 0.5, blue),
        ("Họp đánh giá ngân sách hằng năm", 11, 0.5, yellow),
        ("四半期計画レビュー会議", 11.5, 0.5, green),
        ("Präsentationsvorbereitung", 12, 0.25, blue),
        ("", 12.5, 0.5, yellow),
    ],
]

private let worstCase: [Int: [(String, Double, Double, String)]] = [
    2: [
        ("Design review", 10, 1, blue),
        ("Aleksandra Wiśniewska-Kowalczyk / Jo 1:1", 10, 0.5, green),
        ("Interview: Bartholomew Fitzgerald", 10.5, 1.5, yellow),
    ],
    3: [
        ("Standup", 9, 0.25, blue),
        ("Quick check-in", 9.25, 5.0 / 60, green),
        ("Präsentationsvorbereitung", 11, 1, yellow),
        ("", 14, 1, blue),
    ],
    4: [
        ("四半期計画レビュー会議", 9, 1, green),
        ("🎂 Jo's birthday 🎉", 11, 1, yellow),
        ("https://zoom.us/j/98765432101?pwd=Xk2", 13, 1, blue),
    ],
    5: [
        ("Server maintenance window", 0, 3, blue),
        ("Red-eye flight SFO → JFK", 22.5, 2.5, yellow),
    ],
    6: (0..<12).map { index in
        (["Standup", "Interview loop", "Design crit", "Customer call"][index % 4], 8 + Double(index) / 2, 0.5, [blue, yellow, green][index % 3])
    },
    7: [
        ("Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)", 9, 8.75, green),
    ],
]
#endif
