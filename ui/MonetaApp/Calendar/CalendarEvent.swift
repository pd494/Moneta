import GameplayKit

struct CalendarEvent: Hashable {
    let title: String
    let start: Double
    let length: Double
    let tone: Tone

    var duration: String {
        let minutes = Int(length * 60)
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

private let titles = [
    "Standup", "Design review", "Lunch with Maya", "Gym", "1:1 with Alex", "Dentist", "Focus time", "Coffee chat",
    "Flight to SFO", "Team sync", "Yoga", "Sprint planning", "Call mom", "Quarterly planning with the design team", "Dinner with Ana",
]
private let lengths = [0.5, 1, 1, 1.5, 2]
private let tones: [Tone] = [.blue, .yellow, .green]

@MainActor private var cache: [Date: [CalendarEvent]] = [:]

@MainActor func sampleEvents(on day: Date) -> [CalendarEvent] {
    #if DEBUG
    if let data = UserDefaults.standard.string(forKey: "calendarData") { return fixtureEvents(data, on: day) }
    #endif
    if let events = cache[day] { return events }
    let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
    let random = GKMersenneTwisterRandomSource(seed: UInt64(parts.year! * 10_000 + parts.month! * 100 + parts.day!))
    var events: [CalendarEvent] = []
    var hour = 8 + Double(random.nextInt(upperBound: 2))
    for _ in 0..<random.nextInt(upperBound: 5) where hour < 21 {
        let start = hour + (random.nextBool() ? 0.5 : 0)
        let length = lengths[random.nextInt(upperBound: lengths.count)]
        let title = titles[random.nextInt(upperBound: titles.count)]
        events.append(CalendarEvent(title: title, start: start, length: length, tone: tones[random.nextInt(upperBound: tones.count)]))
        hour = start + length + Double(random.nextInt(upperBound: 3))
    }
    cache[day] = events
    return events
}
