import Foundation

extension RecurringSeries {
    public func split(at original: OriginalStart) -> (head: Recurrence, tail: Recurrence)? {
        guard let rule = recurrence.rule else { return nil }
        var head = rule
        var tail = rule
        head.end = .afterDate(lastMoment(before: original))
        if let count = rule.end.occurrences {
            tail.end = .afterOccurrences(count - occurrences(of: rule, before: original))
        }
        let isBefore = { (date: OriginalStart) in self.instant(of: date) < self.instant(of: original) }
        return try? (
            head: Recurrence(
                rule: head, additions: recurrence.additions.filter(isBefore), exclusions: recurrence.exclusions.filter(isBefore)
            ),
            tail: Recurrence(
                rule: tail, additions: recurrence.additions.filter { !isBefore($0) }, exclusions: recurrence.exclusions.filter { !isBefore($0) }
            )
        )
    }

    private func lastMoment(before original: OriginalStart) -> Date {
        switch original {
        case .day(let day): WallClock.floating(of: day.adding(days: -1))
        case .instant(let instant): instant - 1
        }
    }

    private func occurrences(of rule: Calendar.RecurrenceRule, before original: OriginalStart) -> Int {
        guard let ruleOnly = try? Recurrence(rule: rule) else { return 0 }
        let start = switch first {
        case .allDay(let range): instant(of: .day(range.first))
        case .timed(let range): range.start
        }
        let span = DateInterval(start: start, end: max(start, instant(of: original)))
        return RecurrenceExpander.occurrences(of: RecurringSeries(id: id, first: first, recurrence: ruleOnly, zone: zone), in: span).count
    }

    private func instant(of original: OriginalStart) -> Date {
        switch original {
        case .day(let day): WallClock(zone: zone).instant(of: day, hour: 0, minute: 0, second: 0)
        case .instant(let instant): instant
        }
    }
}
