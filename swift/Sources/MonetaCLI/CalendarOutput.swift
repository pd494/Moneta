import MonetaCore

extension Output {
    func calendars(_ calendars: [CalendarEntry]) {
        if json { return emit(calendars.map(CalendarJSON.init)) }
        print(calendars.isEmpty ? "No calendars." : calendars.map(line).joined(separator: "\n"))
    }

    func calendarReceipt(_ receipt: Receipt, _ verb: String, _ calendar: CalendarEntry?) {
        if json {
            return emit(CalendarReceiptJSON(receipt: receipt.id.description, canUndo: receipt.canUndo, calendar: calendar.map(CalendarJSON.init)))
        }
        print("\(verb)  receipt \(receipt.id)")
        if let calendar { print(line(calendar)) }
    }

    func rules(_ rules: [AclRule]) {
        if json { return emit(rules.map { RuleJSON(scope: $0.scope.description, role: $0.role.rawValue) }) }
        print(rules.isEmpty ? "No rules." : rules.map { "\($0.scope)  \($0.role.rawValue)" }.joined(separator: "\n"))
    }

    private func line(_ calendar: CalendarEntry) -> String {
        let flags = [calendar.isPrimary ? "primary" : nil, calendar.isHidden ? "hidden" : nil].compactMap { $0 }
        return ([calendar.id.remote, calendar.name, calendar.access.rawValue, calendar.timeZone.identifier] + flags).joined(separator: "  ")
    }
}

private struct CalendarJSON: Encodable {
    let id: String
    let name: String
    let description: String?
    let location: String?
    let timeZone: String
    let access: String
    let primary: Bool
    let color: String?
    let hidden: Bool
    let selected: Bool

    init(_ calendar: CalendarEntry) {
        id = calendar.id.remote
        name = calendar.name
        description = calendar.notes
        location = calendar.location
        timeZone = calendar.timeZone.identifier
        access = calendar.access.rawValue
        primary = calendar.isPrimary
        color = calendar.color?.description
        hidden = calendar.isHidden
        selected = calendar.isSelected
    }
}

private struct CalendarReceiptJSON: Encodable {
    let receipt: String
    let canUndo: Bool
    let calendar: CalendarJSON?
}

private struct RuleJSON: Encodable {
    let scope: String
    let role: String
}
