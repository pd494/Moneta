import Moneta
import SwiftUI

struct BookingSettings: View {
    private static let longestText = 100

    @State private var address: URL?

    var body: some View {
        let page = preferences.saved.booking
        Group {
            SettingGroup {
                SettingSwitch(title: "Booking page", note: "People pick a free time in your hours", on: Binding { preferences.saved.booking?.on == true } set: { on in
                    withAnimation(.change) { turn(on) }
                })
            }
            .task(id: page?.secret) {
                address = nil
                if let page { address = await moneta.backend.address(of: page) }
            }
            if let page, page.on { options(Binding { preferences.saved.booking ?? page } set: { preferences.saved.booking = $0 }) }
        }
        .hotReload()
    }

    @ViewBuilder private func options(_ page: Binding<BookingPage>) -> some View {
        SettingGroup {
            SettingField(title: "Title", saved: page.wrappedValue.title, read: Self.name) { preferences.saved.booking?.title = $0 }
            SettingField(title: "Your name", saved: page.wrappedValue.host, read: Self.name) { preferences.saved.booking?.host = $0 }
            SettingField(title: "Address ending", prompt: "Random", saved: page.wrappedValue.ending, keyboard: .URL, read: BookingPage.ending) { preferences.saved.booking?.end(in: $0) }
        }
        SettingGroup {
            SettingMenu(title: "Duration", options: BookingPage.lengths, picked: page.minutes) { EventForm.length(.distantPast, .distantPast + Double($0 * 60)) }
            SettingMenu(title: "Notice", options: BookingPage.notices, picked: page.noticeHours, name: Self.notice)
            SettingMenu(title: "Up to", options: BookingPage.reaches, picked: page.daysAhead, name: Self.reach)
            SettingSwitch(title: preferences.saved.meetingLink == nil ? "Google Meet link" : "Your meeting link", on: page.meet)
        }
        SettingGroup {
            SettingSwitch(title: "Use working hours", on: Binding { page.wrappedValue.hours == nil } set: { usual in
                withAnimation(.change) { preferences.saved.booking?.hours = usual ? nil : preferences.saved.workingHours }
            })
            if let hours = page.wrappedValue.hours { HoursRows(hours: Binding { page.wrappedValue.hours ?? hours } set: { page.wrappedValue.hours = $0 }) }
        }
        VStack(spacing: 12) {
            ShareButtons(title: "Share link", text: address?.absoluteString)
            Caption("Checks all your Google calendars. Bookings land on your main calendar as private events, and no one is emailed.")
        }
        SettingGroup {
            SettingAction(title: "New link", run: askToReplace)
        }
    }

    private static func name(_ typed: String) -> String? { typed.isEmpty ? nil : String(typed.prefix(longestText)) }

    private static func notice(_ hours: Int) -> String {
        switch hours {
        case 1: "1 hour"
        case 24: "1 day"
        case ..<24: "\(hours) hours"
        default: "\(hours / 24) days"
        }
    }

    private static func reach(_ days: Int) -> String {
        switch days {
        case 7: "1 week ahead"
        case 14: "2 weeks ahead"
        case 30: "1 month ahead"
        case 60: "2 months ahead"
        default: "\(days) days ahead"
        }
    }

    private func turn(_ on: Bool) {
        if preferences.saved.booking != nil {
            preferences.saved.booking?.on = on
        } else if on {
            let email = (accountStore.profile ?? accountStore.account(.google))?.email ?? ""
            let known = contactBook.names[email].flatMap(Self.name) ?? Self.name(String(email.prefix { $0 != "@" }))
            preferences.saved.booking = BookingPage(host: known ?? "Me")
        }
    }

    private func askToReplace() {
        popups.ask(PopupQuestion(title: "Replace the link?", message: "The old one stops working.", choices: [PopupChoice(title: "Replace", destructive: true, run: replace)]))
    }

    private func replace() {
        preferences.saved.booking?.renewSecret()
    }
}
