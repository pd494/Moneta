import Moneta
import SwiftUI

struct SettingsList: View {
    enum Page {
        case calendars, home, weekStart

        var title: String {
            switch self {
            case .calendars: "Calendars"
            case .home: "New events"
            case .weekStart: "Week starts on"
            }
        }
    }

    let show: (Page) -> Void

    var body: some View {
        let calendars = eventStore.loaded.calendars
        VStack(spacing: 0) {
            if let account = calendars.first(where: { $0.primary == true })?.summary {
                SettingRow(title: account, detail: "Showing \(calendars.count(where: eventStore.isShown)) of \(calendars.count) calendars") {
                    show(.calendars)
                } leading: {
                    Face(guest: EventForm.Guest(email: account, name: account), size: 26)
                }
            }
            if let home = eventStore.home {
                SettingRow("New events", symbol: "calendar.badge.plus", value: EventStore.label(home), dot: Tone(hex: home.backgroundColor).faint) { show(.home) }
            }
            SettingRow("Week starts on", symbol: "calendar", value: eventStore.weekStart.name) { show(.weekStart) }
        }
        .hotReload()
    }
}

struct SettingChoices: View {
    let page: SettingsList.Page
    let picked: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .calendars:
                ForEach(eventStore.loaded.calendars, id: \.id) { calendar in
                    choice(calendar, on: eventStore.isShown(calendar)) { eventStore.toggle(calendar) }
                }
            case .home:
                ForEach(eventStore.writable, id: \.id) { calendar in
                    choice(calendar, on: calendar.id == eventStore.home?.id) {
                        eventStore.setHome(calendar)
                        picked()
                    }
                }
            case .weekStart:
                ForEach(WeekStart.allCases, id: \.self) { day in
                    Choice(title: day.name, on: day == eventStore.weekStart, accent: .violet) {
                        eventStore.setWeekStart(day)
                        picked()
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: eventStore.shown)
        .hotReload()
    }

    private func choice(_ calendar: CalendarListEntry, on: Bool, pick: @escaping () -> Void) -> some View {
        Choice(title: EventStore.label(calendar), dot: Tone(hex: calendar.backgroundColor).faint, on: on, accent: .violet, action: pick)
    }
}
