import Moneta
import SwiftUI

struct BookingSettings: View {
    private static let longestText = 100

    @State private var address: URL?

    var body: some View {
        let page = preferences.saved.booking
        Group {
            SettingGroup {
                SettingSwitch(title: "Booking page", note: "People pick a free time in your working hours", on: Binding { preferences.saved.booking?.on == true } set: { on in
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
            BookingField(title: "Title", saved: page.wrappedValue.title, longest: Self.longestText) { preferences.saved.booking?.title = $0 }
            BookingField(title: "Your name", saved: page.wrappedValue.host, longest: Self.longestText) { preferences.saved.booking?.host = $0 }
        }
        SettingGroup {
            SettingMenu(title: "Length", options: BookingPage.lengths, picked: page.minutes) { EventForm.length(.distantPast, .distantPast + Double($0 * 60)) }
            SettingMenu(title: "Notice", options: BookingPage.notices, picked: page.noticeHours, name: Self.notice)
            SettingMenu(title: "Up to", options: BookingPage.reaches, picked: page.daysAhead, name: Self.reach)
            SettingSwitch(title: "Google Meet link", on: page.meet)
        }
        VStack(spacing: 12) {
            ShareButtons(title: "Share link", text: address?.absoluteString)
            Caption("Checks all your Google calendars. Bookings land on your main calendar as private events, and no one is emailed.")
        }
        SettingGroup {
            SettingAction(title: "New link", run: askToReplace)
        }
    }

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
        } else if on, let email = accountStore.profile?.email {
            let known = contactBook.names[email].flatMap { $0.isEmpty ? nil : $0 }
            preferences.saved.booking = BookingPage(host: String((known ?? String(email.prefix { $0 != "@" })).prefix(Self.longestText)))
        }
    }

    private func askToReplace() {
        popups.ask(PopupQuestion(title: "Replace the link?", message: "The old one stops working.", choices: [PopupChoice(title: "Replace", destructive: true, run: replace)]))
    }

    private func replace() {
        guard let old = preferences.saved.booking else { return }
        var new = BookingPage(host: old.host)
        new.on = old.on
        new.title = old.title
        new.minutes = old.minutes
        new.noticeHours = old.noticeHours
        new.daysAhead = old.daysAhead
        new.meet = old.meet
        preferences.saved.booking = new
    }
}

private struct BookingField: View {
    private let title: String
    private let saved: String
    private let longest: Int
    private let keep: (String) -> Void
    @State private var text: String
    @FocusState private var typing: Bool

    init(title: String, saved: String, longest: Int, keep: @escaping (String) -> Void) {
        self.title = title
        self.saved = saved
        self.longest = longest
        self.keep = keep
        _text = State(initialValue: saved)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.text(13, weight: 400)).foregroundStyle(Color.muted).accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical)
                .typed(in: .row, tint: .violet)
                .focused($typing)
                .submitLabel(.done)
                .onReturn(in: $text) { _ in typing = false }
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingRow()
        .contentShape(.rect)
        .onTapGesture { typing = true }
        .onChange(of: typing) { if !typing { commit() } }
        .onChange(of: saved) { if !typing { text = saved } }
        .onDisappear(perform: commit)
        .hotReload()
    }

    private func commit() {
        let typed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longest))
        text = typed.isEmpty ? saved : typed
        if text != saved { keep(text) }
    }
}
