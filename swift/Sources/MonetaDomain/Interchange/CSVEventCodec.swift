import Foundation

public enum CSVEventCodec {
    public static func decode(_ text: String, calendar: CalendarID, zone: TimeZone) throws(InterchangeError) -> ImportReport {
        try ImportReport.checkSize(text)
        let rows = try CSVTable.rows(text)
        guard let header = rows.first else { throw .missingHeader("Subject") }
        var columns: [String: Int] = [:]
        for (index, name) in header.enumerated() {
            let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            if columns[key] == nil { columns[key] = index }
        }
        for required in ["Subject", "Start Date"] where columns[required.lowercased()] == nil {
            throw .missingHeader(required)
        }

        var events: [ImportedEvent] = []
        var skipped: [SkippedEntry] = []
        for (offset, row) in rows.enumerated().dropFirst() where row.contains(where: { !$0.isEmpty }) {
            let record = Record(columns: columns, cells: row)
            do throws(InterchangeError) {
                let draft = try draft(from: record, calendar: calendar, zone: zone)
                events.append(ImportedEvent(uid: nil, draft: draft, status: .confirmed, organizer: nil))
            } catch {
                skipped.append(SkippedEntry(position: offset + 1, reason: error))
            }
        }
        return ImportReport(events: events, skipped: skipped)
    }

    private struct Record {
        let columns: [String: Int]
        let cells: [String]

        func value(_ name: String) -> String? {
            guard let index = columns[name.lowercased()], index < cells.count else { return nil }
            let trimmed = cells[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        func flag(_ name: String) -> Bool { value(name)?.lowercased() == "true" }
    }

    private static func draft(from record: Record, calendar: CalendarID, zone: TimeZone) throws(InterchangeError) -> EventDraft {
        guard let subject = record.value("Subject") else { throw .missingField("Subject") }
        guard let startText = record.value("Start Date") else { throw .missingField("Start Date") }
        let startDay = try day(startText, field: "Start Date")
        let endDay = try record.value("End Date").map { (text) throws(InterchangeError) in try day(text, field: "End Date") }

        let time: EventTime
        if !record.flag("All Day Event"), let startTime = record.value("Start Time") {
            let clock = WallClock(zone: zone)
            let start = try instant(on: startDay, at: startTime, field: "Start Time", clock: clock)
            let end: Date
            if let endTime = record.value("End Time") {
                end = try instant(on: endDay ?? startDay, at: endTime, field: "End Time", clock: clock)
            } else if let endDay {
                end = try instant(on: endDay, at: startTime, field: "Start Time", clock: clock)
            } else {
                end = start + 3600
            }
            time = .timed(try translating { () throws(DomainError) in try TimedRange(start: start, end: end, zone: zone) })
        } else {
            let last = endDay ?? startDay
            time = .allDay(try translating { () throws(DomainError) in try DayRange(first: startDay, endExclusive: last.adding(days: 1)) })
        }

        var draft = EventDraft(calendar: calendar, title: subject, time: time)
        draft.notes = record.value("Description")
        draft.location = record.value("Location")
        if record.flag("Private") { draft.visibility = .private }
        return draft
    }

    private static func day(_ text: String, field: String) throws(InterchangeError) -> CivilDate {
        let slashParts = text.split(separator: "/", omittingEmptySubsequences: false).compactMap { Int($0) }
        let parsed: CivilDate? = if slashParts.count == 3, text.split(separator: "/").count == 3 {
            CivilDate(year: slashParts[2] < 100 ? 2000 + slashParts[2] : slashParts[2], month: slashParts[0], day: slashParts[1])
        } else {
            CivilDate(text)
        }
        guard let parsed else { throw .invalidValue(field: field, value: text) }
        return parsed
    }

    private static func instant(on day: CivilDate, at text: String, field: String, clock: WallClock) throws(InterchangeError) -> Date {
        let invalid = InterchangeError.invalidValue(field: field, value: text)
        var body = text.uppercased().replacingOccurrences(of: " ", with: "")
        var meridiem: String?
        for suffix in ["AM", "PM"] where body.hasSuffix(suffix) {
            meridiem = suffix
            body = String(body.dropLast(2))
        }
        let numbers = body.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(numbers.count), let hour = numbers[0], let minute = numbers[1] else { throw invalid }
        let second = numbers.count == 3 ? numbers[2] : 0
        guard let second, (0..<60).contains(minute), (0..<60).contains(second) else { throw invalid }
        let resolvedHour: Int
        switch meridiem {
        case nil:
            resolvedHour = hour
        case "AM" where (1...12).contains(hour):
            resolvedHour = hour % 12
        case "PM" where (1...12).contains(hour):
            resolvedHour = hour % 12 + 12
        default:
            throw invalid
        }
        guard (0..<24).contains(resolvedHour) else { throw invalid }
        return clock.instant(of: day, hour: resolvedHour, minute: minute, second: second)
    }
}
