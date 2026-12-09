import Foundation
import MonetaCore

struct QuickAddReport {
    let add: QuickAdd
    let calendar: CalendarEntry?
    let today: CivilDate
}

enum QuickAddOutcome {
    case dryRun
    case todosUnavailable
    case sent(Receipt)

    var note: String? {
        switch self {
        case .dryRun: "Dry run. Nothing was sent."
        case .todosUnavailable: "Todo commands are not available yet. Nothing was sent."
        case .sent: nil
        }
    }
}

extension Output {
    func quickAdd(_ report: QuickAddReport, outcome: QuickAddOutcome, _ moneta: Moneta) async {
        let receipt: Receipt? = if case .sent(let receipt) = outcome { receipt } else { nil }
        if json {
            let details = await receipt.asyncMap { await receiptDetails($0, moneta).0 }
            return emit(QuickAddJSON(report, note: outcome.note, receipt: details))
        }
        print(understood(report).joined(separator: "\n"))
        if let receipt {
            await self.receipt(receipt, "created", moneta)
        } else if let note = outcome.note {
            print(note)
        }
    }

    private func understood(_ report: QuickAddReport) -> [String] {
        let add = report.add
        var lines: [String]
        switch add.kind {
        case .event(let time): lines = ["event       \(add.title)", "when        \(when(time))"]
        case .todo(let due, let estimate):
            lines = ["todo        \(add.title)"]
            if let due { lines.append("due         \(dueText(due))") }
            if let estimate { lines.append("estimate    \(Int(estimate.components.seconds / 60))m") }
        }
        if case .event = add.kind, let calendar = report.calendar { lines.append("calendar    \(calendar.name)") }
        if let location = add.location { lines.append("location    \(location)") }
        if let repeats = recurrenceLines(report) { lines.append("repeats     \(repeats.joined(separator: " "))") }
        if !add.guests.isEmpty { lines.append("guests      \(add.guests.map(\.rawValue).joined(separator: ", "))") }
        if add.conference != nil { lines.append("conference  requested") }
        return lines
    }

    private func dueText(_ due: TodoDue) -> String {
        switch due {
        case .day(let day): day.description
        case .at(let instant): format(instant, "EEE MMM d HH:mm")
        }
    }
}

func recurrenceLines(_ report: QuickAddReport) -> [String]? {
    guard let recurrence = report.add.recurrence else { return nil }
    let start: EventTime = switch report.add.kind {
    case .event(let time): time
    case .todo: .allDay(DayRange(day: report.today))
    }
    return RFC5545.format(recurrence, start: start)
}

private struct QuickAddJSON: Encodable {
    let kind: String
    let title: String
    let start: String?
    let end: String?
    let allDay: Bool?
    let due: String?
    let estimateMinutes: Int?
    let calendar: String?
    let location: String?
    let repeats: [String]?
    let guests: [String]
    let conference: Bool
    let sent: Bool
    let note: String?
    let receipt: ReceiptJSON?

    init(_ report: QuickAddReport, note: String?, receipt: ReceiptJSON?) {
        let add = report.add
        title = add.title
        location = add.location
        repeats = recurrenceLines(report)
        guests = add.guests.map(\.rawValue)
        conference = add.conference != nil
        sent = receipt != nil
        self.note = note
        self.receipt = receipt
        switch add.kind {
        case .event(let time):
            kind = "event"
            calendar = report.calendar?.id.remote
            due = nil
            estimateMinutes = nil
            switch time {
            case .timed(let range): (start, end, allDay) = (range.start.ISO8601Format(), range.end.ISO8601Format(), false)
            case .allDay(let days): (start, end, allDay) = (days.first.description, days.endExclusive.description, true)
            }
        case .todo(let dueDate, let estimate):
            kind = "todo"
            calendar = nil
            (start, end, allDay) = (nil, nil, nil)
            due = dueDate.map { dueDate in
                switch dueDate {
                case .day(let day): day.description
                case .at(let instant): instant.ISO8601Format()
                }
            }
            estimateMinutes = estimate.map { Int($0.components.seconds / 60) }
        }
    }
}

extension Optional {
    fileprivate func asyncMap<Result>(_ transform: (Wrapped) async -> Result) async -> Result? {
        guard let self else { return nil }
        return await transform(self)
    }
}
