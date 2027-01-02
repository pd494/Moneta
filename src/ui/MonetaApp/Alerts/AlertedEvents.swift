import SwiftUI

struct AlertedEvents: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        let tapped = eventStore.opened == nil ? eventAlerts.tapped.flatMap { eventStore.loaded.event($0, zone: eventStore.drawn.zone) } : nil
        content
            .onChange(of: ObjectIdentifier(eventStore.drawn.occurrences)) {
                eventAlerts.plan()
                liveEvents.plan()
            }
            .onChange(of: todoStore.finishedCount) { liveEvents.plan() }
            .onChange(of: todoStore.status) { liveEvents.plan() }
            .onChange(of: preferences.saved.live) { liveEvents.plan() }
            .onChange(of: phase) {
                switch phase {
                case .active: eventAlerts.plan()
                case .background: eventAlerts.askForRefresh()
                default: break
                }
                liveEvents.moved(to: phase)
            }
            .onChange(of: eventStore.opened == nil && todoStore.opened == nil) { _, closed in if closed { eventAlerts.cardClosed() } }
            .onChange(of: tapped?.id, initial: true) {
                guard let tapped else { return }
                eventAlerts.tapped = nil
                eventStore.open(tapped, as: CalendarEvent(tapped, in: eventStore.drawn.zone))
            }
    }
}
