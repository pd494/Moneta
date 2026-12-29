import AppIntents
import CoreSpotlight
import Moneta
import UIKit

@available(iOS 27, *)
@AppEntity(schema: .calendar.calendar)
struct SpokenCalendar {
    static let defaultQuery = SpokenCalendarQuery()

    let id: String
    var title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    @MainActor init(_ calendar: CalendarListEntry) {
        id = calendar.id
        title = EventStore.label(calendar)
    }
}

@available(iOS 27, *)
struct SpokenCalendarQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [SpokenCalendar] {
        try await SiriData.read()
        return eventStore.loaded.calendars.filter { identifiers.contains($0.id) }.map(SpokenCalendar.init)
    }

    @MainActor func entities(matching text: String) async throws -> [SpokenCalendar] {
        try await suggestedEntities().filter { $0.title.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() async throws -> [SpokenCalendar] {
        try await SiriData.read()
        return eventStore.writable.map(SpokenCalendar.init)
    }

    @MainActor func defaultResult() async -> SpokenCalendar? {
        try? await SiriData.read()
        return eventStore.home.map(SpokenCalendar.init)
    }
}

@available(iOS 27, *)
@AppEnum(schema: .calendar.attendeeStatus)
enum SpokenAnswer: String {
    case accepted, declined, tentative

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.accepted: "Accepted", .declined: "Declined", .tentative: "Maybe"]
}

@available(iOS 27, *)
@AppEnum(schema: .calendar.attendeeType)
enum SpokenGuestKind: String {
    case person

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.person: "Person"]
}

@available(iOS 27, *)
@AppEntity(schema: .calendar.attendee)
struct SpokenGuest: TransientAppEntity {
    var person: IntentPerson
    var status: SpokenAnswer?
    var isAttendanceOptional: Bool
    var type: SpokenGuestKind?

    var displayRepresentation: DisplayRepresentation { "Guest" }
}

@available(iOS 27, *)
@AppEnum(schema: .calendar.eventStatus)
enum SpokenEventStatus: String {
    case confirmed, tentative, cancelled

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.confirmed: "Confirmed", .tentative: "Tentative", .cancelled: "Cancelled"]
}

@available(iOS 27, *)
@AppEnum(schema: .calendar.eventSpan)
enum SpokenSpan: String {
    case this, future, all

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.this: "This event only", .future: "This and later events", .all: "All events"]

    var scope: Scope {
        switch self {
        case .this: .this
        case .future: .following
        case .all: .all
        }
    }
}

@available(iOS 27, *)
@UnionValue
enum SpokenPlace {
    case address(String)

    var text: String {
        switch self {
        case .address(let address): address
        }
    }
}

@available(iOS 27, *)
@UnionValue
enum SpokenAlarm {
    case duration(Duration)
}

@available(iOS 27, *)
@AppEntity(schema: .calendar.event)
struct SpokenEvent: IndexedEntity {
    static let defaultQuery = SpokenEventQuery()

    let id: String
    var calendar: SpokenCalendar
    var title: String
    var startDate: Date
    var endDate: Date
    var isAllDay: Bool
    var recurrence: Calendar.RecurrenceRule?
    var note: AttributedString?
    var travelTime: Duration?
    var location: SpokenPlace?
    var virtualLocation: URL?
    var status: SpokenEventStatus?
    var alarms: [SpokenAlarm]
    var organizers: [IntentPerson]
    var attendees: [SpokenGuest]

    var displayRepresentation: DisplayRepresentation {
        let day = startDate.formatted(.dateTime.weekday().month().day())
        let time = isAllDay ? "All day" : startDate.formatted(date: .omitted, time: .shortened)
        return DisplayRepresentation(title: "\(title)", subtitle: "\(day), \(time)")
    }

    @MainActor init?(_ event: Event) {
        guard let entry = eventStore.calendar(of: event), let id = EventSpot(event).text else { return nil }
        let zone = eventStore.drawn.zone
        self.id = id
        calendar = SpokenCalendar(entry)
        title = event.summary ?? "(No title)"
        startDate = event.start.instant(in: zone)
        endDate = event.end.instant(in: zone)
        isAllDay = event.start.isDay
        recurrence = eventStore.rules(of: event).first { $0.hasPrefix("RRULE:") }.flatMap { Repeat(rule: String($0.dropFirst("RRULE:".count))).spoken(in: .current) }
        note = event.notes.isEmpty ? nil : AttributedString(event.notes)
        travelTime = nil
        location = event.location.map(SpokenPlace.address)
        virtualLocation = event.callLink
        status = event.myAnswer == .tentative ? .tentative : .confirmed
        alarms = []
        organizers = []
        attendees = []
    }
}

@available(iOS 27, *)
struct SpokenEventQuery: EntityStringQuery {
    private static let most = 20

    @MainActor func entities(for identifiers: [String]) async throws -> [SpokenEvent] {
        try await SiriData.read()
        return identifiers.compactMap(SiriData.event).compactMap(SpokenEvent.init)
    }

    @MainActor func entities(matching text: String) async throws -> [SpokenEvent] {
        try await SiriData.read()
        return Array(SiriData.indexed.filter { $0.label.localizedStandardContains(text) }.compactMap(eventStore.event).compactMap(SpokenEvent.init).prefix(Self.most))
    }

    @MainActor func suggestedEntities() async throws -> [SpokenEvent] {
        try await SiriData.read()
        return Array(SiriData.indexed.filter { $0.end > .now }.compactMap(eventStore.event).compactMap(SpokenEvent.init).prefix(Self.most))
    }
}

@available(iOS 27, *)
@AppIntent(schema: .calendar.createEvent)
struct CreateSpokenEvent {
    var title: String
    var startDate: Date
    var endDate: Date?
    var location: SpokenPlace?
    var calendar: SpokenCalendar
    var isAllDay: Bool
    var recurrence: Calendar.RecurrenceRule?
    var attendees: [SpokenGuest]
    var note: AttributedString?

    @MainActor func perform() async throws -> some ReturnsValue<SpokenEvent> & ProvidesDialog {
        try await SiriData.read()
        guard let entry = eventStore.writable.first(where: { $0.id == calendar.id }) else { throw SiriError.noCalendar }
        let zone = eventStore.drawn.zone
        var edit = EventEdit()
        edit.title = title
        edit.location = location?.text
        edit.description = note.map { String($0.characters) }
        if let recurrence, let repeating = Repeat(recurrence) {
            edit.recurrence = ["RRULE:" + repeating.rule]
            edit.ends = RepeatEnd(recurrence.end, in: zone)
        }
        let times = SiriData.times(startDate, endDate, allDay: isAllDay)
        edit.setTimes(start: times.start, end: times.end, allDay: isAllDay, from: nil, zone: zone)
        guard let id = eventStore.add(edit, in: entry) else { throw SiriError.unsaved }
        try await SiriData.sendEvents()
        guard let saved = eventStore.loaded.events.first(where: { $0.id == id }), let event = SpokenEvent(saved) else { throw SiriError.unsaved }
        return .result(value: event, dialog: attendees.isEmpty ? "Added \u{201C}\(title)\u{201D}." : "Added \u{201C}\(title)\u{201D} without guests. You can invite people in Moneta.")
    }
}

@available(iOS 27, *)
@AppIntent(schema: .calendar.updateEvent)
struct UpdateSpokenEvent {
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    var event: SpokenEvent
    var title: String?
    var attendees: [SpokenGuest]?
    var startDate: Date?
    var endDate: Date?
    var isAllDay: Bool?
    var calendar: SpokenCalendar?
    var recurrence: Calendar.RecurrenceRule?
    var note: String?
    var location: SpokenPlace?
    var span: SpokenSpan?

    @MainActor func perform() async throws -> some ReturnsValue<SpokenEvent> {
        try await SiriData.read()
        guard attendees?.isEmpty != false else { throw SiriError.guests }
        guard let old = SiriData.event(event.id) else { throw SiriError.goneEvent }
        let zone = eventStore.drawn.zone
        let before = (start: old.start.instant(in: zone), end: old.end.instant(in: zone), allDay: old.start.isDay)
        var edit = EventEdit()
        edit.title = title
        if case .set(let note) = $note.valueState { edit.description = note ?? "" }
        if case .set(let place) = $location.valueState { edit.location = place?.text ?? "" }
        if let calendar, calendar.id != old.calendar { edit.calendar = calendar.id }
        if case .set(let spoken) = $recurrence.valueState {
            edit.recurrence = spoken.flatMap(Repeat.init).map { ["RRULE:" + $0.rule] } ?? []
            if let spoken { edit.ends = RepeatEnd(spoken.end, in: zone) }
        }
        if startDate != nil || endDate != nil || isAllDay != nil {
            let start = startDate ?? before.start, allDay = isAllDay ?? before.allDay
            let kept = allDay == before.allDay ? start + before.end.timeIntervalSince(before.start) : nil
            let times = SiriData.times(start, endDate ?? kept, allDay: allDay)
            edit.setTimes(start: times.start, end: times.end, allDay: allDay, from: before, zone: zone)
            if !allDay { edit.startZone = zone }
        }
        try eventStore.change(old, edit, across: span?.scope ?? .this)
        try await SiriData.sendEvents()
        let start = edit.start ?? before.start
        let spot = EventSpot(event: old.recurringEventId ?? old.id, calendar: edit.calendar ?? old.calendar ?? "", account: old.account, start: start)
        let saved = eventStore.loaded.event(spot, zone: zone) ?? eventStore.loaded.events.first { $0.id == old.id }
        return .result(value: saved.flatMap(SpokenEvent.init) ?? event)
    }
}

@available(iOS 27, *)
@AppIntent(schema: .calendar.deleteEvent)
struct DeleteSpokenEvent {
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    var entity: SpokenEvent
    var span: SpokenSpan?

    @MainActor func perform() async throws -> some IntentResult {
        try await SiriData.read()
        guard let event = SiriData.event(entity.id) else { throw SiriError.goneEvent }
        try eventStore.change(event, nil, across: span?.scope ?? .this)
        try await SiriData.sendEvents()
        return .result()
    }
}

@available(iOS 27, *)
@AppIntent(schema: .system.open)
struct OpenSpokenEvent: OpenIntent {
    static let supportedModes: IntentModes = .foreground(.immediate)

    var target: SpokenEvent

    @MainActor func perform() async throws -> some IntentResult {
        try await SiriData.read()
        guard let spot = EventSpot(text: target.id) else { throw SiriError.goneEvent }
        await UIApplication.shared.open(WidgetLink.day(spot.start).url())
        eventAlerts.tapped = spot
        return .result()
    }
}

extension EventSpot {
    @MainActor init(_ event: Event) {
        self.init(event: event.recurringEventId ?? event.id, calendar: event.calendar ?? "", account: event.account,
                  start: (event.originalStartTime ?? event.start).instant(in: eventStore.drawn.zone))
    }

    var text: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    init?(text: String) {
        guard let spot = try? JSONDecoder().decode(EventSpot.self, from: Data(text.utf8)) else { return nil }
        self = spot
    }
}
