import Foundation
import Moneta

@MainActor let demoMode = DemoMode()

@MainActor @Observable final class DemoMode {
    private(set) var calendars: LoadedCalendars?
    private(set) var visit = 0

    var on: Bool { calendars != nil }

    func start() {
        turn(to: DemoData.calendars)
        accountStore.useDemo()
    }

    func stop() { turn(to: nil) }

    private func turn(to calendars: LoadedCalendars?) {
        self.calendars = calendars
        visit += 1
        forgetEverything()
        eventStore.renewWrites()
        calendarStore.renewChanges()
    }
}
