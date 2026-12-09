struct EventPatch: Sendable, Hashable, Codable {
    let fields: [EventField]
    let values: Event

    var isEmpty: Bool { fields.isEmpty }

    func reverting(_ before: Event) -> EventPatch { EventPatch(fields: fields, values: before) }

    func applied(to event: Event) -> Event {
        fields.reduce(event) { $0.copying($1, from: values) }
    }
}

extension EventPatch {
    init(from before: Event, to after: Event) {
        self.init(fields: EventField.allCases.filter { before.copying($0, from: after) != before }, values: after)
    }
}

extension Event {
    func copying(_ field: EventField, from other: Event) -> Event {
        var copy = self
        switch field {
        case .title: copy.title = other.title
        case .time: copy.time = other.time
        case .kind: copy.kind = other.kind
        case .status: copy.status = other.status
        case .location: copy.location = other.location
        case .notes: copy.notes = other.notes
        case .attendees: copy.attendees = other.attendees
        case .guestPermissions: copy.guestPermissions = other.guestPermissions
        case .reminders: copy.reminders = other.reminders
        case .conference: copy.conference = other.conference
        case .appearance: copy.appearance = other.appearance
        case .visibility: copy.visibility = other.visibility
        case .availability: copy.availability = other.availability
        case .attachments: copy.attachments = other.attachments
        case .todo: copy.todo = other.todo
        case .recurrence: copy.role = other.role
        }
        return copy
    }
}
