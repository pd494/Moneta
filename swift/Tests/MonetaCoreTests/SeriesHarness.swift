import Foundation
@testable import MonetaCore
import Testing

extension Harness {
    static let newYork = TimeZone(identifier: "America/New_York")!
    static let autumn = DateInterval(start: newYork("2026-10-01 00:00"), end: newYork("2027-01-01 00:00"))

    static func newYork(_ text: String) -> Date {
        let parts = text.split { $0 == "-" || $0 == " " || $0 == ":" }.compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))!
    }

    static func halfHour(at text: String) -> EventTime {
        let start = newYork(text)
        return .timed(try! TimedRange(start: start, end: start + 1800, zone: newYork))
    }

    static func key(_ series: EventID, _ start: String) -> OccurrenceKey {
        OccurrenceKey(series: series, originalStart: .instant(newYork(start)))
    }

    func createSeries(
        _ rule: String = "FREQ=WEEKLY;COUNT=6", at start: String = "2026-10-20 09:00", _ change: (inout EventDraft) -> Void = { _ in }
    ) async throws -> EventID {
        var draft = EventDraft(calendar: Self.primary, title: "Standup", time: Self.halfHour(at: start))
        draft.recurrence = try RFC5545.parse(["RRULE:\(rule)"], start: draft.time)
        change(&draft)
        return try await create(draft)
    }

    func schedule(_ range: DateInterval = autumn, on device: Moneta? = nil) async throws -> [String] {
        let agenda = try #require(await (device ?? moneta).agenda(in: range).first { _ in true })
        let formatter = DateFormatter()
        formatter.timeZone = Self.newYork
        formatter.dateFormat = "MM-dd HH:mm"
        return agenda.occurrences.map { occurrence in
            guard case .timed(let range) = occurrence.time else { return occurrence.event.title }
            return "\(formatter.string(from: range.start)) \(occurrence.event.title)"
        }
    }

    func anotherDevice() async throws -> Moneta {
        let device = try await Moneta.open(store: Store(file: nil), provider: fake)
        try await device.syncNow()
        return device
    }
}

extension Receipt {
    var createdEvent: EventID? {
        created.lazy.compactMap { if case .event(let id) = $0 { id } else { nil } }.first
    }
}
