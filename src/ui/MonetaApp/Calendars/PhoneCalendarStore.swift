import EventKit
import Moneta
import SwiftUI

@MainActor let phoneCalendars = PhoneCalendarStore()

@MainActor @Observable final class PhoneCalendarStore {
    private static let key = "phoneCalendars"
    private static let namesKey = "phoneEventNames"

    private(set) var on = UserDefaults.standard.bool(forKey: key)
    private(set) var denied = false
    private(set) var found = PhoneCalendars()
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var names = UserDefaults.standard.dictionary(forKey: namesKey) as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(names, forKey: Self.namesKey) }
    }

    var shown: Bool { on && !denied }

    var listed: PhoneCalendars { found.without(Set(accountStore.calendarAccounts.map { $0.email.lowercased() })) }

    func show(_ on: Bool) {
        if on, demoMode.on { return eventStore.failure = "Sign in to add Apple calendars." }
        turn(on)
        Task { await load() }
    }

    func clear() {
        turn(false)
        denied = false
    }

    private func turn(_ on: Bool) {
        self.on = on
        UserDefaults.standard.set(on, forKey: Self.key)
        guard !on else { return }
        watching?.cancel()
        watching = nil
        names = [:]
        keep(PhoneCalendars(), showing: eventStore.sentWrites)
    }

    func load() async {
        stale = true
        let task = reading ?? Task {
            while stale {
                stale = false
                await readOnce()
            }
            reading = nil
        }
        reading = task
        await task.value
    }

    private func readOnce() async {
        guard on, EventStore.launchFixture == nil else { return }
        let allowed = (try? await access.requestFullAccessToEvents()) == true
        denied = !allowed
        guard allowed else { return keep(PhoneCalendars(), showing: eventStore.sentWrites) }
        watch()
        let sent = eventStore.sentWrites
        let latest = await Self.read(names)
        if on { keep(latest, showing: sent) }
    }

    private func keep(_ latest: PhoneCalendars, showing sent: Set<Int>) {
        let confirmed = eventStore.confirm(sent, by: latest)
        guard latest != found || confirmed else { return }
        found = latest
        eventStore.update()
    }

    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) { await load() }
        }
    }

    func save(_ write: EventWrite) throws {
        let change = try PhoneChange(write)
        if case .new(let id) = change.target, names.values.contains(id) { return }
        do {
            guard let event = try event(for: change) else { return }
            if change.deletes { return try access.remove(event, span: change.onlyThis ? .thisEvent : .futureEvents, commit: true) }
            let old = event.calendarItemIdentifier
            try event.take(change, in: access)
            try access.save(event, span: change.onlyThis && event.isOccurrence ? .thisEvent : .futureEvents, commit: true)
            rename(event.calendarItemIdentifier, from: old, for: change)
            try skip(change.skipped, of: event)
        } catch {
            access.reset()
            throw error
        }
    }

    private func rename(_ new: String, from old: String, for change: PhoneChange) {
        if case .new(let id) = change.target { return names[new] = id }
        guard new != old, !change.onlyThis else { return }
        names[new] = change.following ?? names[old] ?? old
        if change.following == nil { names[old] = nil }
    }

    private func skip(_ slots: [Date], of event: EKEvent) throws {
        for slot in slots {
            if let skipped = occurrence(of: event, at: slot, in: DateInterval(start: slot, duration: 60)) { try access.remove(skipped, span: .thisEvent, commit: true) }
        }
    }

    private func event(for change: PhoneChange) throws -> EKEvent? {
        let found: EKEvent? = switch change.target {
        case .new: EKEvent(eventStore: access)
        case .item(let id): item(id)
        case .occurrence(let id, let slot): occurrence(of: id, at: slot)
        }
        if found == nil, !change.deletes { throw EKError(.eventNotMutable) }
        return found
    }

    private func item(_ id: String) -> EKEvent? {
        access.calendarItem(withIdentifier: names.first { $0.value == id }?.key ?? id) as? EKEvent
    }

    private func occurrence(of id: String, at slot: Date) -> EKEvent? {
        guard let series = item(id) else { return nil }
        return occurrence(of: series, at: slot, in: DateInterval(start: slot, duration: 60)) ?? occurrence(of: series, at: slot, in: Self.window)
    }

    private func occurrence(of series: EKEvent, at slot: Date, in window: DateInterval) -> EKEvent? {
        guard let calendar = series.calendar else { return nil }
        let uid = series.seriesUID
        return access.events(matching: access.predicateForEvents(withStart: window.start, end: window.end, calendars: [calendar])).first { $0.occurrenceDate == slot && $0.seriesUID == uid }
    }

    nonisolated private static var window: DateInterval {
        let calendar = Calendar.current
        return DateInterval(start: calendar.date(byAdding: .year, value: -1, to: .now)!, end: calendar.date(byAdding: .year, value: 2, to: .now)!)
    }

    @concurrent private static func read(_ names: [String: String]) async -> PhoneCalendars {
        let store = EKEventStore(), window = window, home = store.defaultCalendarForNewEvents?.calendarIdentifier
        let all = store.calendars(for: .event).filter { $0.type != .birthday }
        let calendars = all.filter { $0.calendarIdentifier == home } + all.filter { $0.calendarIdentifier != home }
        guard !calendars.isEmpty else { return PhoneCalendars() }
        let events = store.events(matching: store.predicateForEvents(withStart: window.start, end: window.end, calendars: calendars)).filter { $0.status != .canceled }
        func name(_ event: EKEvent) -> String { names[event.calendarItemIdentifier] ?? event.calendarItemIdentifier }
        var series: [PhoneCalendars.Series] = [], ids: [String: String] = [:]
        for event in events where event.hasRecurrenceRules && !event.isDetached && ids[event.seriesUID] == nil {
            guard let first = store.calendarItem(withIdentifier: event.calendarItemIdentifier) as? EKEvent else { continue }
            let id = name(event)
            ids[event.seriesUID] = id
            series.append(PhoneCalendars.Series(first: PhoneCalendars.Item(first, id: id, slot: nil), rules: (first.recurrenceRules ?? []).map { "RRULE:" + $0.rule }))
        }
        let items = events.map { event in
            let slot = event.isOccurrence ? PhoneCalendars.Slot(series: ids[event.seriesUID] ?? name(event), date: event.occurrenceDate ?? event.startDate, changed: event.isDetached) : nil
            return PhoneCalendars.Item(event, id: name(event), slot: slot)
        }
        return PhoneCalendars(calendars.map(PhoneCalendars.Calendar.init), items: items, series: series, in: window)
    }
}

private extension EKEvent {
    var isOccurrence: Bool { hasRecurrenceRules || isDetached }

    var seriesUID: String {
        let uid = calendarItemExternalIdentifier ?? calendarItemIdentifier
        return (calendar?.calendarIdentifier ?? "") + (uid.components(separatedBy: "/RID=").first ?? uid)
    }

    var timedAlarms: [EKAlarm] { (alarms ?? []).filter { $0.absoluteDate == nil && $0.structuredLocation == nil } }

    func take(_ change: PhoneChange, in store: EKEventStore) throws {
        if let id = change.calendar {
            guard let found = store.calendar(withIdentifier: id) else { throw EKError(.noCalendar) }
            calendar = found
        }
        if let title = change.title { self.title = title }
        if let place = change.place { location = place.isEmpty ? nil : place }
        if let notes = change.notes { self.notes = notes.isEmpty ? nil : notes }
        if let times = change.times {
            isAllDay = times.allDay
            timeZone = times.allDay ? nil : times.zone
            startDate = times.start
            endDate = times.allDay ? max(times.end - 1, times.start) : times.end
        }
        if let rules = change.rules {
            recurrenceRules = try rules.map { line in
                guard let rule = EKRecurrenceRule(Repeat(rule: String(line.dropFirst("RRULE:".count)))) else { throw EKError(.eventNotMutable) }
                return rule
            }
        }
        if let free = change.free { availability = free ? .free : .busy }
        if let alerts = change.alerts {
            timedAlarms.forEach(removeAlarm)
            alerts.forEach { addAlarm(EKAlarm(relativeOffset: TimeInterval(-$0 * 60))) }
        }
    }
}

private extension PhoneCalendars.Calendar {
    init(_ calendar: EKCalendar) {
        self.init(
            id: calendar.calendarIdentifier, name: calendar.title, color: UIColor(cgColor: calendar.cgColor).hex, source: calendar.source?.title ?? "",
            mine: calendar.allowsContentModifications)
    }
}

private extension PhoneCalendars.Item {
    init(_ event: EKEvent, id: String, slot: PhoneCalendars.Slot?) {
        self.init(
            id: id, uid: event.calendarItemExternalIdentifier, calendar: event.calendar.calendarIdentifier, title: event.title ?? "",
            start: event.startDate, end: event.endDate, allDay: event.isAllDay, zone: event.timeZone, place: event.location, notes: event.notes,
            free: event.availability == .free || event.isAllDay && event.availability == .notSupported, alerts: Set(event.timedAlarms.map { Int(-$0.relativeOffset / 60) }).sorted(),
            guests: (event.attendees ?? []).compactMap(PhoneCalendars.Guest.init), organizer: event.organizer.flatMap(PhoneCalendars.Guest.init), slot: slot)
    }
}

private extension PhoneCalendars.Guest {
    init?(_ guest: EKParticipant) {
        guard guest.participantType != .room, guest.participantType != .resource else { return nil }
        let answer: Event.Response = switch guest.participantStatus {
        case .accepted: .accepted
        case .declined: .declined
        case .tentative: .tentative
        default: .needsAction
        }
        self.init(email: guest.url.absoluteString.replacing(/^(mailto|tel):/, with: "").removingPercentEncoding ?? guest.url.absoluteString, name: guest.name, answer: answer, me: guest.isCurrentUser)
    }
}

private extension UIColor {
    var hex: String {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return "#" + [red, green, blue].map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}
