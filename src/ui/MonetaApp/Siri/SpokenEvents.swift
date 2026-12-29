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
        DisplayRepresentation(title: "\(title)", subtitle: "\(EventForm.day(startDate)), \(isAllDay ? "All day" : EventForm.clock(startDate))")
    }

    @MainActor init?(_ event: Event) {
        guard let entry = eventStore.calendar(of: event) else { return nil }
        let zone = eventStore.drawn.zone
        id = EventSpot(event, in: zone).text
        calendar = SpokenCalendar(entry)
        title = CalendarEvent(event, in: zone).label
        startDate = event.start.instant(in: zone)
        isAllDay = event.start.isDay
        endDate = event.end.instant(in: zone) - (event.start.isDay ? 1 : 0)
        let rules = eventStore.rules(of: event)
        recurrence = rules.first { $0.hasPrefix("RRULE:") }.flatMap { Repeat(rule: String($0.dropFirst("RRULE:".count))).spoken(in: .current, until: RepeatEnd(rules: rules, in: zone)) }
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
        try await found { $0.label.localizedStandardContains(text) }
    }

    @MainActor func suggestedEntities() async throws -> [SpokenEvent] {
        try await found { $0.end > .now }
    }

    @MainActor private func found(where fits: (CalendarEvent) -> Bool) async throws -> [SpokenEvent] {
        try await SiriData.read()
        let rows = SiriData.indexed.filter(fits), now = Date.now
        let nearest = rows.filter { $0.end > now } + rows.filter { $0.end <= now }.reversed()
        return Array(nearest.lazy.compactMap { eventStore.event($0) }.compactMap { SpokenEvent($0) }.prefix(Self.most))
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
        try await SiriData.readCalendars()
        guard let entry = eventStore.writable.first(where: { $0.id == calendar.id }) else { throw SiriError.noCalendar }
        let zone = eventStore.drawn.zone
        var edit = EventEdit()
        edit.title = title
        edit.location = location?.text
        edit.description = note.map { String($0.characters) }
        if let recurrence, !edit.follow(recurrence, in: zone) { throw SiriError.noRepeat }
        let times = SiriData.times(startDate, endDate, allDay: isAllDay)
        edit.setTimes(start: times.start, end: times.end, allDay: isAllDay, from: nil, zone: zone)
        guard let event = SpokenEvent(try await SiriData.add(edit, in: entry)) else { throw SiriError.unsaved }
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
        edit.description = note
        edit.location = location?.text
        if let calendar, calendar.id != old.calendar { edit.calendar = calendar.id }
        if let recurrence, recurrence != event.recurrence, !edit.follow(recurrence, in: zone) { throw SiriError.noRepeat }
        if startDate != nil || endDate != nil || isAllDay != nil {
            let start = startDate ?? before.start, allDay = isAllDay ?? before.allDay
            let kept = allDay == before.allDay ? before.end.moved(from: before.start, to: start, allDay: allDay, in: zone) : nil
            let times = SiriData.times(start, endDate ?? kept, allDay: allDay)
            edit.setTimes(start: times.start, end: times.end, allDay: allDay, from: before, zone: zone)
        }
        let series = try eventStore.change(old, edit, across: span?.scope ?? .this)
        try await SiriData.sendEvents()
        let start = edit.start ?? before.start
        let home = eventStore.loaded.calendars.first { $0.id == edit.calendar ?? old.calendar }
        let spot = EventSpot(event: series, calendar: home?.id ?? "", account: home?.account, start: start)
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
        _ = try eventStore.change(event, nil, across: span?.scope ?? .this)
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

extension Date {
    fileprivate func moved(from old: Date, to new: Date, allDay: Bool, in zone: TimeZone) -> Date {
        guard allDay else { return new + timeIntervalSince(old) }
        let calendar = Calendar.current(in: zone)
        let days = calendar.dateComponents([.day], from: old, to: self).day ?? 1
        return calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: new))!
    }
}
