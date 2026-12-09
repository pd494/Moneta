import Foundation
import MonetaCore

struct Output {
    let json: Bool

    func receipt(_ receipt: Receipt, _ verb: String, _ moneta: Moneta, _ target: EventID? = nil) async {
        let (details, occurrence) = await receiptDetails(receipt, moneta, target)
        if json { return emit(details) }
        print("\(verb)  receipt \(receipt.id)")
        if let occurrence { print(line(occurrence)) }
    }

    func receiptDetails(_ receipt: Receipt, _ moneta: Moneta, _ target: EventID? = nil) async -> (ReceiptJSON, Occurrence?) {
        let created = receipt.created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first
        let occurrence: Occurrence? = if let id = target ?? created { await moneta.event(id).first { _ in true } ?? nil } else { nil }
        let details = ReceiptJSON(receipt: receipt.id.description, canUndo: receipt.canUndo, event: occurrence.map(EventJSON.init))
        return (details, occurrence)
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

    func sync(_ report: SyncReport, _ status: SyncStatus?) {
        guard let status else { return }
        let pulls = status.lastPull.sorted { $0.key.remote < $1.key.remote }
        if json {
            return emit(SyncJSON(
                sent: report.sent, pulled: report.pulled, pending: status.pending, backingOff: status.backingOff,
                failed: status.failed, lastPull: Dictionary(pulls.map { ($0.key.remote, $0.value.ISO8601Format()) }) { $1 }
            ))
        }
        print("sent \(report.sent)  pulled \(report.pulled)")
        print("pending \(status.pending)  backing off \(status.backingOff)  failed \(status.failed)")
        for (calendar, date) in pulls { print("last pull  \(calendar.remote)  \(format(date, "EEE MMM d HH:mm:ss"))") }
    }

    func outbox(_ items: [OutboxItem]) {
        if json { return emit(items.map(OutboxJSON.init)) }
        print(items.isEmpty ? "The outbox is empty." : items.map(line).joined(separator: "\n"))
    }

    private func line(_ item: OutboxItem) -> String {
        let delivery = switch item.delivery {
        case .pending: "pending"
        case .backingOff(let until): "backing off until \(format(until, "HH:mm:ss"))"
        case .failed: "failed"
        }
        let parts = ["op \(item.id)", item.lane, "\(item.action) \(item.event)", delivery, "attempts \(item.attempts)"]
        return (parts + [item.lastError].compactMap { $0 }).joined(separator: "  ")
    }

    func line(_ occurrence: Occurrence) -> String {
        [occurrence.event.id.description, when(occurrence.time), occurrence.event.title,
         "[\(occurrence.calendar.name)]", occurrence.sync.rawValue].joined(separator: "  ")
    }

    func when(_ time: EventTime) -> String {
        switch time {
        case .timed(let range):
            let sameDay = Calendar.current.isDate(range.start, inSameDayAs: range.end)
            return format(range.start, "EEE MMM d HH:mm") + "–" + format(range.end, sameDay ? "HH:mm" : "EEE MMM d HH:mm")
        case .allDay(let days):
            let last = days.endExclusive.adding(days: -1)
            return days.dayCount == 1 ? "\(days.first) all day" : "\(days.first) – \(last) all day"
        }
    }

    func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    func emit(_ value: some Encodable) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self))
    }
}

private struct SyncJSON: Encodable {
    let sent: Int
    let pulled: Int
    let pending: Int
    let backingOff: Int
    let failed: Int
    let lastPull: [String: String]
}

private struct OutboxJSON: Encodable {
    let op: String
    let lane: String
    let action: String
    let event: String
    let state: String
    let nextAttempt: String?
    let attempts: Int
    let lastError: String?

    init(_ item: OutboxItem) {
        op = item.id.description
        lane = item.lane
        action = item.action.rawValue
        event = item.event.description
        attempts = item.attempts
        lastError = item.lastError
        (state, nextAttempt) = switch item.delivery {
        case .pending: ("pending", nil)
        case .backingOff(let until): ("backingOff", until.ISO8601Format())
        case .failed: ("failed", nil)
        }
    }
}

struct ReceiptJSON: Encodable {
    let receipt: String
    let canUndo: Bool
    let event: EventJSON?
}

struct EventJSON: Encodable {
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
