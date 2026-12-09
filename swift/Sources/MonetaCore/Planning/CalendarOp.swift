enum CalendarOp: Sendable, Hashable, Codable {
    case create(CalendarDraft)
    case update(CalendarID, CalendarPatch)
    case delete(CalendarID)
    case clear(CalendarID)
    case subscribe(CalendarID)
    case unsubscribe(CalendarID)
    case share(CalendarID, AclRule)
    case unshare(CalendarID, AclScope)
    case transferOwnership(CalendarID, to: EmailAddress)
}

enum CalendarField: String, Sendable, Hashable, Codable, CaseIterable {
    case name, notes, location, timeZone
    case color, isHidden, isSelected, defaultReminders, notifications

    var isShared: Bool {
        switch self {
        case .name, .notes, .location, .timeZone: true
        case .color, .isHidden, .isSelected, .defaultReminders, .notifications: false
        }
    }
}

struct CalendarPatch: Sendable, Hashable, Codable {
    let fields: [CalendarField]
    let values: CalendarEntry

    init(from before: CalendarEntry, to after: CalendarEntry) {
        fields = CalendarField.allCases.filter { before.copying($0, from: after) != before }
        values = after
    }

    private init(fields: [CalendarField], values: CalendarEntry) {
        self.fields = fields
        self.values = values
    }

    var isEmpty: Bool { fields.isEmpty }
    var changesSharedFields: Bool { fields.contains(where: \.isShared) }

    func reverting(_ before: CalendarEntry) -> CalendarPatch { CalendarPatch(fields: fields, values: before) }

    func applied(to calendar: CalendarEntry) -> CalendarEntry {
        fields.reduce(calendar) { $0.copying($1, from: values) }
    }
}

extension CalendarEntry {
    func copying(_ field: CalendarField, from other: CalendarEntry) -> CalendarEntry {
        var copy = self
        switch field {
        case .name: copy.name = other.name
        case .notes: copy.notes = other.notes
        case .location: copy.location = other.location
        case .timeZone: copy.timeZone = other.timeZone
        case .color: copy.color = other.color
        case .isHidden: copy.isHidden = other.isHidden
        case .isSelected: copy.isSelected = other.isSelected
        case .defaultReminders: copy.defaultReminders = other.defaultReminders
        case .notifications: copy.notifications = other.notifications
        }
        return copy
    }
}
