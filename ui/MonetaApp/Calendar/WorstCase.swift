#if DEBUG
import Foundation

func fixtureEvents(_ data: String, on day: Date) -> [CalendarEvent] {
    let weekday = Calendar.current.component(.weekday, from: day)
    switch data {
    case "empty":
        return []
    case "one":
        return weekday == 4 ? [CalendarEvent(title: "Team sync", start: 10, length: 1, tone: .blue)] : []
    default:
        return worstCase[weekday] ?? []
    }
}

private let worstCase: [Int: [CalendarEvent]] = [
    2: [
        CalendarEvent(title: "Design review", start: 10, length: 1, tone: .blue),
        CalendarEvent(title: "Aleksandra Wiśniewska-Kowalczyk / Jo 1:1", start: 10, length: 0.5, tone: .green),
        CalendarEvent(title: "Interview: Bartholomew Fitzgerald", start: 10.5, length: 1.5, tone: .yellow),
    ],
    3: [
        CalendarEvent(title: "Standup", start: 9, length: 0.25, tone: .blue),
        CalendarEvent(title: "Quick check-in", start: 9.25, length: 5.0 / 60, tone: .green),
        CalendarEvent(title: "Präsentationsvorbereitung", start: 11, length: 1, tone: .yellow),
        CalendarEvent(title: "", start: 14, length: 1, tone: .blue),
    ],
    4: [
        CalendarEvent(title: "四半期計画レビュー会議", start: 9, length: 1, tone: .green),
        CalendarEvent(title: "🎂 Jo's birthday 🎉", start: 11, length: 1, tone: .yellow),
        CalendarEvent(title: "https://zoom.us/j/98765432101?pwd=Xk2", start: 13, length: 1, tone: .blue),
    ],
    5: [
        CalendarEvent(title: "Server maintenance window", start: 0, length: 3, tone: .blue),
        CalendarEvent(title: "Red-eye flight SFO → JFK", start: 22.5, length: 2.5, tone: .yellow),
    ],
    6: (0..<12).map { index in
        CalendarEvent(title: ["Standup", "Interview loop", "Design crit", "Customer call"][index % 4],
                      start: 8 + Double(index) / 2, length: 0.5, tone: [.blue, .yellow, .green][index % 3])
    },
    7: [
        CalendarEvent(title: "Quarterly business review with Northwind Industries Holdings leadership team (Q4 FY26)",
                      start: 9, length: 8.75, tone: .green),
    ],
]
#endif
