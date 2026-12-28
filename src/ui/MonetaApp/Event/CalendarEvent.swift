import Moneta
import SwiftUI

struct CalendarEvent: Hashable, Identifiable {
    static let over = 0.7

    let id: String
    let title: String
    var start: Date
    var end: Date
    var allDay = false
    let tone: Tone
    var answer = Event.Response.accepted
    var calendar = ""
    var occurrence: Occurrences.Occurrence?

    var declined: Bool { answer == .declined }

    var label: String { title.isEmpty ? "(No title)" : title }

    var inAllDayRow: Bool { allDay || end >= Calendar.current.date(byAdding: .day, value: 1, to: start)! }

    var duration: String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    func overlaps(_ day: Date) -> Bool {
        start < Calendar.current.date(byAdding: .day, value: 1, to: day)! && end > day
    }
}

extension CalendarEvent {
    init(_ event: Event, in zone: TimeZone) {
        let color = event.color ?? EventForm.hex(event.colorId)
        self.init(id: event.id, title: event.summary ?? "", start: event.start.instant(in: zone), end: event.end.instant(in: zone), allDay: event.start.isDay,
                  tone: Tone(hex: color), answer: event.myAnswer ?? .accepted, calendar: event.calendar ?? "")
    }
}
