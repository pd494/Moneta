import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let account = accountStore.profile { ProfileWords(account: account) }
            SettingEntries("You") {
                SettingEntry(symbol: "person.fill", tone: .orange, title: "Accounts", expired: expired(accountStore.calendarAccounts)) { show(.accounts) }
                SettingEntry(symbol: "link", tone: .pink, title: "Connections", expired: expired(accountStore.accounts.filter { AccountKind.connections.contains($0.kind) })) { show(.connections) }
            }
            SettingEntries("Moneta") {
                if !accountStore.needsCalendar {
                    SettingEntry(symbol: "calendar", tone: .blue, title: "Calendars") { show(.calendars) }
                }
                SettingEntry(symbol: "plus.rectangle.fill", tone: .violet, title: "Events") { show(.section(.events)) }
                SettingEntry(symbol: "bell.fill", tone: .yellow, title: "Alerts") { show(.section(.alerts)) }
                SettingEntry(symbol: "capsule.fill", tone: .teal, title: "Dynamic Island") { show(.section(.live)) }
                SettingEntry(symbol: "clock.fill", tone: .green, title: "Time and week") { show(.section(.time)) }
                SettingEntry(symbol: "circle.lefthalf.filled", tone: .gray, title: "Appearance") { show(.section(.appearance)) }
            }
            SettingEntries {
                SettingEntry(symbol: "rectangle.portrait.and.arrow.right", tone: .red, title: signingOut ? "Signing out…" : "Sign out", opens: false, open: leave).disabled(signingOut)
            }
            version
        }
        .hotReload()
    }

    private func expired(_ accounts: [Account]) -> Bool { accounts.contains { $0.status == .needsReauth } }

    private var version: some View {
        let app = Bundle.main.infoDictionary ?? [:]
        return Text("Moneta \(app["CFBundleShortVersionString"] as? String ?? "") (\(app["CFBundleVersion"] as? String ?? ""))")
            .font(.text(12, weight: 400, digits: true))
            .foregroundStyle(Color.muted)
            .frame(maxWidth: .infinity)
    }
}

private extension Tone {
    static let orange = Tone(hex: "#E8854A")
    static let pink = Tone(hex: "#E0609A")
    static let violet = Tone(hex: "#7B6CE0")
    static let teal = Tone(hex: "#4DB6AC")
    static let red = Tone(hex: "#E5484D")
    static let gray = Tone(hex: "#8E8E93")
}

private struct ProfileWords: View {
    let account: Account

    var body: some View {
        let name = contactBook.name(of: account.guest)
        HStack(spacing: 14) {
            ProfileFace(size: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.breakingEmails).font(.text(21, weight: 700)).tracking(-0.3).foregroundStyle(Color.cardInk).lineLimit(2).minimumScaleFactor(0.8)
                if name != account.email {
                    Text(account.email.breakingEmails).font(.text(14, weight: 400)).foregroundStyle(Color.muted).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .accessibilityElement()
        .accessibilityLabel(name == account.email ? name : "\(name), \(account.email)")
        .hotReload()
    }
}

private struct SettingEntries<Rows: View>: View {
    private let title: String?
    private let rows: Rows

    init(_ title: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                Text(title).font(.text(13, weight: 600)).foregroundStyle(Color.muted).padding(.horizontal, 8).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: rows) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Hairline().padding(.leading, 8 + SettingEntry.icon + SettingEntry.gap).padding(.trailing, 8) }
                        row
                    }
                }
            }
        }
        .hotReload()
    }
}

private struct SettingEntry: View {
    static var icon: CGFloat { 32 * textSize.scale }
    static let gap: CGFloat = 14

    let symbol: String
    let tone: Tone
    let title: String
    var expired = false
    var opens = true
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Self.gap) {
                Image(systemName: symbol)
                    .font(.symbol(14, weight: .bold))
                    .foregroundStyle(tone.label)
                    .frame(width: Self.icon, height: Self.icon)
                    .background(tone.fill, in: .circle)
                    .accessibilityHidden(true)
                Text(title).font(.text(16, weight: 600)).foregroundStyle(Color.cardInk).frame(maxWidth: .infinity, alignment: .leading)
                if expired { Circle().fill(Color.nowLine).frame(width: 9, height: 9) }
                if opens { SettingArrow() }
            }
            .settingRow()
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityValue(expired ? "Needs a new sign-in" : "")
        .hotReload()
    }
}
