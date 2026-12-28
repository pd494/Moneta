import Moneta
import SwiftUI

struct AllDayAlerts: View {
    private static let usual = [-540, 420, 900, 2340, 9540]

    let calendar: CalendarListEntry

    private var chosen: [Int] { preferences.saved.allDayAlerts[calendar.id] ?? [] }

    var body: some View {
        SettingPage(title: "All-day alerts") {
            VStack(spacing: 0) {
                Caption("For events that last all day.")
                ForEach(Self.usual, id: \.self) { minutes in
                    let on = chosen.contains(minutes)
                    Choice(title: Self.name(minutes), last: minutes == Self.usual.last, on: on, accent: .violetInk) {
                        preferences.saved.allDayAlerts[calendar.id] = on ? chosen.filter { $0 != minutes } : chosen + [minutes]
                    }
                }
            }
        }
        .hotReload()
    }

    static func name(_ minutes: Int) -> String {
        let days = Int((Double(minutes) / 1440).rounded(.up))
        let time = (Calendar.current.startOfDay(for: .now) + Double(days * 1440 - minutes) * 60).formatted(date: .omitted, time: .shortened)
        return switch days {
        case 0: "On the day at \(time)"
        case 1: "The day before at \(time)"
        case 7: "A week before at \(time)"
        default: "\(days) days before at \(time)"
        }
    }
}

struct CalendarEmails: View {
    let opened: CalendarListEntry

    private var calendar: CalendarListEntry { eventStore.loaded.calendars.first { $0.id == opened.id } ?? opened }

    var body: some View {
        SettingPage(title: "Emails") {
            SettingGroup("Google writes to your own address about") {
                ForEach(CalendarNotification.Kind.allCases, id: \.self) { kind in
                    SettingSwitch(title: kind.title, on: Binding { calendar.emails.contains(kind) } set: { set(kind, on: $0) })
                }
            }
        }
        .hotReload()
    }

    private func set(_ kind: CalendarNotification.Kind, on: Bool) {
        calendarStore.edit(calendar, CalendarEdit(emails: on ? calendar.emails.union([kind]) : calendar.emails.subtracting([kind])))
    }
}

struct CalendarZone: View {
    let calendar: CalendarListEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingPage(title: "Time zone") {
            ZoneSearchList(picked: calendar.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current) { zone in
                calendarStore.edit(calendar, CalendarEdit(timeZone: zone))
                dismiss()
            }
        }
        .scrollDismissesKeyboard(.never)
        .hotReload()
    }
}

private extension CalendarNotification.Kind {
    var title: String {
        switch self {
        case .eventCreation: "New events"
        case .eventChange: "Changed events"
        case .eventCancellation: "Cancelled events"
        case .eventResponse: "Replies from guests"
        case .agenda: "Daily agenda"
        }
    }
}
