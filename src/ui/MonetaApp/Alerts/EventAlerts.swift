import BackgroundTasks
import Moneta
import SwiftUI
import UserNotifications
import os

@MainActor let eventAlerts = EventAlerts()

@MainActor @Observable final class EventAlerts: NSObject {
    nonisolated static let refreshID = "app.moneta.ios.alerts"
    private static let refreshDelay: TimeInterval = 900
    private static let refreshLimit = Duration.seconds(15)
    private static let settingsLimit = Duration.seconds(10)
    private static let log = Logger(subsystem: "app.moneta", category: "alerts")

    private enum Action: String { case join, snooze }

    private nonisolated static let most = 60
    private static let demoDelay: TimeInterval = 5

    private(set) var denied = false
    var tapped: EventSpot?
    @ObservationIgnored private var asks = false
    @ObservationIgnored private var demonstrated = false
    @ObservationIgnored private var planning: Task<Void, Never>?

    func listen() {
        let minutes = preferences.saved.snoozeMinutes
        let snooze = UNNotificationAction(identifier: "\(Action.snooze.rawValue) \(minutes)", title: "Snooze \(minutes) min", options: [], icon: UNNotificationActionIcon(systemImageName: "clock"))
        let join = UNNotificationAction(identifier: Action.join.rawValue, title: "Join", options: .foreground, icon: UNNotificationActionIcon(systemImageName: "video"))
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(identifier: EventAlert.plainCategory, actions: [snooze], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: EventAlert.callCategory, actions: [join, snooze], intentIdentifiers: [], options: []),
        ])
        center.delegate = self
    }

    func cardClosed() {
        asks = true
        plan()
    }

    func plan() {
        guard !demoMode.on else { return }
        let loaded = eventStore.loaded
        guard !loaded.calendars.isEmpty else { return }
        let calendars = loaded.calendars.filter(eventStore.isShown)
        let last = planning
        last?.cancel()
        planning = Task {
            await last?.value
            guard !Task.isCancelled else { return }
            let fixture = EventStore.fixture != nil
            let alerts = if fixture { demo(loaded) } else { await Self.soonest(in: loaded, calendars, preferences.saved) }
            let allowed = await Self.allowed(asking: asks && !alerts.isEmpty)
            guard !Task.isCancelled else { return }
            asks = false
            denied = allowed == false
            guard allowed == true, !fixture || !alerts.isEmpty else { return }
            await Self.schedule(alerts, in: loaded, calendars, sound: preferences.saved.alertSound)
            demonstrated = fixture && !Task.isCancelled
        }
    }

    func askForRefresh() {
        guard EventStore.fixture == nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = min(.now + Self.refreshDelay, liveEvents.nextChange ?? .distantFuture)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Self.log.error("Asking for a background refresh failed: \(error.localizedDescription)")
        }
    }

    func refresh() async {
        let sync = Task { await eventStore.refreshInBackground() }
        let limit = Task {
            try await Task.sleep(for: Self.refreshLimit)
            sync.cancel()
        }
        let saved = await withTaskCancellationHandler { await sync.value } onCancel: { sync.cancel() }
        limit.cancel()
        if !demoMode.on, await moneta.backend.signedOut {
            eventStore.clear()
            clear()
            liveEvents.clear()
            await planning?.value
            return await liveEvents.settle()
        }
        askForRefresh()
        await todoStore.finishSending(within: Self.settingsLimit)
        guard saved else { return }
        plan()
        await planning?.value
        await liveEvents.refresh()
    }

    func clear() {
        let last = planning
        last?.cancel()
        tapped = nil
        asks = false
        planning = Task {
            await last?.value
            let center = UNUserNotificationCenter.current()
            center.removeAllPendingNotificationRequests()
            center.removeAllDeliveredNotifications()
        }
    }

    private func demo(_ loaded: LoadedCalendars) -> [EventAlert] {
        guard UserDefaults.standard.bool(forKey: "alertDemo"), !demonstrated else { return [] }
        let event = loaded.events.first { $0.videoLink != nil } ?? loaded.events.first { $0.recurrence == nil }
        let fires = Date.now + Self.demoDelay
        return event.map { [EventAlert($0, start: fires + 600, fires: fires, zone: .current)] } ?? []
    }

    @concurrent private static func soonest(in loaded: LoadedCalendars, _ calendars: [CalendarListEntry], _ choices: Preferences.Saved) async -> [EventAlert] {
        guard choices.alerts else { return [] }
        return EventAlert.soonest(most, of: loaded.events, in: calendars, allDay: choices.allDayAlerts, answeredOnly: choices.alertsAnsweredOnly, after: .now, zone: .current)
    }

    @concurrent private static func allowed(asking: Bool) async -> Bool? {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            guard asking else { return nil }
            return try? await center.requestAuthorization(options: [.alert, .sound])
        case .denied: return false
        default: return true
        }
    }

    @concurrent private static func schedule(_ alerts: [EventAlert], in loaded: LoadedCalendars, _ calendars: [CalendarListEntry], sound: Bool) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let planned = Set(alerts.map(\.id))
        let stale = pending.filter { request in
            guard !planned.contains(request.identifier) else { return false }
            guard let alert = request.content.alert, alert.snoozed else { return true }
            guard calendars.contains(where: { $0.id == alert.calendar && $0.account == alert.account }),
                let event = loaded.event(alert, zone: .current) else { return true }
            return event.declined || event.start.instant(in: .current) != alert.start
        }
        center.removePendingNotificationRequests(withIdentifiers: stale.map(\.identifier))
        let kept = pending.filter { ($0.content.sound != nil) == sound }.compactMap(\.content.alert)
        for alert in alerts where !kept.contains(alert) && !Task.isCancelled {
            try? await center.add(alert.request(sound: sound))
        }
    }
}

extension EventAlerts: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        guard let alert = response.notification.request.content.alert else { return }
        let action = response.actionIdentifier.split(separator: " ")
        let minutes = action.last.flatMap { Double($0) } ?? 0
        switch action.first.flatMap({ Action(rawValue: String($0)) }) {
        case .snooze: center.add(alert.snoozed(until: .now + minutes * 60, zone: .current).request(sound: response.notification.request.content.sound != nil))
        case .join: Task { @MainActor in if let call = alert.call { await UIApplication.shared.open(call) } }
        case nil: Task { @MainActor in tapped = alert.spot }
        }
    }
}

private extension EventAlert {
    static let plainCategory = "event"
    static let callCategory = "call"

    func request(sound: Bool) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound ? .default : nil
        content.categoryIdentifier = call == nil ? Self.plainCategory : Self.callCategory
        content.threadIdentifier = event
        content.userInfo = ["alert": try! JSONEncoder().encode(self)]
        let time = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: max(fires, Date.now + 2))
        return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: false))
    }
}

private extension UNNotificationContent {
    var alert: EventAlert? {
        (userInfo["alert"] as? Data).flatMap { try? JSONDecoder().decode(EventAlert.self, from: $0) }
    }
}
