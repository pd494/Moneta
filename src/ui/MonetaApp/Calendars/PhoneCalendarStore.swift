import EventKit
import Moneta
import SwiftUI

@MainActor let phoneCalendars = PhoneCalendarStore()

@MainActor @Observable final class PhoneCalendarStore {
    private static let key = "phoneCalendars"

    private(set) var on = UserDefaults.standard.bool(forKey: key)
    private(set) var denied = false
    private(set) var found = PhoneCalendars()
    @ObservationIgnored private let access = EKEventStore()
    @ObservationIgnored private var watching: Task<Void, Never>?

    var listed: PhoneCalendars { found.without(Set(accountStore.calendarAccounts.map { $0.email.lowercased() })) }

    func show(_ on: Bool) {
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
        keep(PhoneCalendars())
    }

    func load() async {
        guard on, EventStore.launchFixture == nil else { return }
        let allowed = (try? await access.requestFullAccessToEvents()) == true
        denied = !allowed
        guard allowed else { return keep(PhoneCalendars()) }
        watch()
        let latest = await Self.read()
        if on { keep(latest) }
    }

    private func keep(_ latest: PhoneCalendars) {
        guard latest != found else { return }
        found = latest
        eventStore.update()
    }

    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged).map({ _ in }) { await load() }
        }
    }

    @concurrent private static func read() async -> PhoneCalendars {
        let store = EKEventStore(), calendar = Calendar.current
        let start = calendar.date(byAdding: .year, value: -1, to: .now)!, end = calendar.date(byAdding: .year, value: 2, to: .now)!
        let calendars = store.calendars(for: .event).filter { $0.type != .birthday }
        guard !calendars.isEmpty else { return PhoneCalendars() }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars))
        return PhoneCalendars(calendars.map(PhoneCalendars.Calendar.init), items: events.filter { $0.status != .canceled }.map(PhoneCalendars.Item.init))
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
    init(_ event: EKEvent) {
        self.init(
            id: event.calendarItemIdentifier, uid: event.calendarItemExternalIdentifier, calendar: event.calendar.calendarIdentifier, title: event.title ?? "",
            start: event.startDate, end: event.endDate, allDay: event.isAllDay, zone: event.timeZone, place: event.location, notes: event.notes,
            free: event.availability == .free || event.isAllDay && event.availability == .notSupported, guests: (event.attendees ?? []).compactMap(PhoneCalendars.Guest.init))
    }
}

private extension PhoneCalendars.Guest {
    init?(_ guest: EKParticipant) {
        guard guest.url.scheme == "mailto", guest.participantType != .room, guest.participantType != .resource else { return nil }
        let answer: Event.Response = switch guest.participantStatus {
        case .accepted: .accepted
        case .declined: .declined
        case .tentative: .tentative
        default: .needsAction
        }
        self.init(email: String(guest.url.absoluteString.dropFirst("mailto:".count)).removingPercentEncoding ?? "", name: guest.name, answer: answer, me: guest.isCurrentUser)
    }
}

private extension UIColor {
    var hex: String {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return "#" + [red, green, blue].map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}
