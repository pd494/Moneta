import Foundation
import MonetaCore

struct Output {
    let json: Bool

    func receipt(_ receipt: Receipt, _ verb: String, _ moneta: Moneta, _ target: EventID? = nil) async {
        let created = receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first
        let occurrence: Occurrence? = if let id = target ?? created { await moneta.event(id).first { _ in true } ?? nil } else { nil }
        if json {
            return emit(ReceiptJSON(receipt: receipt.id.description, canUndo: receipt.canUndo, event: occurrence.map(EventJSON.init)))
        }
        print("\(verb)  receipt \(receipt.id)")
        if let occurrence { print(line(occurrence)) }
    }

    func list(_ occurrences: [Occurrence]) {
        if json { return emit(occurrences.map(EventJSON.init)) }
        print(occurrences.isEmpty ? "No events." : occurrences.map(line).joined(separator: "\n"))
    }

    func show(_ occurrence: Occurrence) {
        if json { return emit(EventJSON(occurrence)) }
        let details = [occurrence.event.location.map { "location  \($0)" }, occurrence.event.notes.map { "notes     \($0)" }]
        print(([line(occurrence)] + details.compactMap { $0 }).joined(separator: "\n"))
    }

    private func line(_ occurrence: Occurrence) -> String {
        [occurrence.event.id.description, when(occurrence.time), occurrence.event.title,
         "[\(occurrence.calendar.name)]", occurrence.sync.rawValue].joined(separator: "  ")
    }

    private func when(_ time: EventTime) -> String {
        switch time {
        case .timed(let range):
            let sameDay = Calendar.current.isDate(range.start, inSameDayAs: range.end)
            return format(range.start, "EEE MMM d HH:mm") + "–" + format(range.end, sameDay ? "HH:mm" : "EEE MMM d HH:mm")
        case .allDay(let days):
            let last = days.endExclusive.adding(days: -1)
            return days.dayCount == 1 ? "\(days.first) all day" : "\(days.first) – \(last) all day"
        }
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    private func emit(_ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self))
    }
}

private struct ReceiptJSON: Encodable {
    let receipt: String
    let canUndo: Bool
    let event: EventJSON?
}

private struct EventJSON: Encodable {
    let id: String
    let title: String
    let calendar: String
    let start: String
    let end: String
    let allDay: Bool
    let location: String?
    let notes: String?
    let sync: String

    init(_ occurrence: Occurrence) {
        let event = occurrence.event
        id = event.id.description
        title = event.title
        calendar = occurrence.calendar.id.remote
        location = event.location
        notes = event.notes
        sync = occurrence.sync.rawValue
        switch occurrence.time {
        case .timed(let range):
            (start, end, allDay) = (range.start.ISO8601Format(), range.end.ISO8601Format(), false)
        case .allDay(let days):
            (start, end, allDay) = (days.first.description, days.endExclusive.description, true)
        }
    }
}
