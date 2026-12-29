import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void
    @State private var reviewingWeek = false
    @State private var sharingTimes = false

    var body: some View {
        Group {
            VStack(spacing: 8) {
                if let account = accountStore.profile { ProfileBlock(account: account) { show(.account(account)) } }
                SettingGroup {
                    SettingEntry(symbol: "person.2.fill", title: "Accounts", expired: expired(accountStore.calendarAccounts)) { show(.accounts) }
                    SettingEntry(symbol: "puzzlepiece.extension.fill", title: "Connections", expired: expired(accountStore.accounts.filter { AccountKind.connections.contains($0.kind) })) { show(.connections) }
                }
            }
            SettingGroup {
                if !accountStore.needsCalendar { SettingEntry(symbol: "calendar", title: "Calendars") { show(.calendars) } }
                SettingEntry(symbol: "plus.square.fill", title: "Events") { show(.section(.events)) }
                SettingEntry(symbol: "bell.fill", title: "Alerts") { show(.section(.alerts)) }
                SettingEntry(symbol: "capsule.fill", title: "Dynamic Island") { show(.section(.live)) }
                SettingEntry(symbol: "clock.fill", title: "Time and week") { show(.section(.time)) }
                SettingEntry(symbol: "circle.lefthalf.filled", title: "Appearance") { show(.section(.appearance)) }
            }
            if !accountStore.needsCalendar {
                SettingGroup {
                    SettingEntry(symbol: "chart.bar.fill", title: "Your week") { reviewingWeek = true }
                    SettingEntry(symbol: "square.and.arrow.up.fill", title: "Share free times") { sharingTimes = true }
                }
                .sheet(isPresented: $reviewingWeek) { YourWeek(day: .now) }
                .sheet(isPresented: $sharingTimes) { FreeTimes() }
            }
            VStack(spacing: 16) {
                SettingEntry(symbol: "rectangle.portrait.and.arrow.right.fill", title: signingOut ? "Signing out…" : "Sign out", open: leave).disabled(signingOut)
                version
            }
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

private struct ProfileBlock: View {
    let account: Account
    let open: () -> Void

    var body: some View {
        let name = contactBook.name(of: account.guest), tone = AccountFace.tone(of: account)
        Button(action: open) {
            HStack(spacing: 12) {
                Capsule().fill(tone.faint).frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.breakingEmails).font(.text(18, weight: 700)).tracking(-0.2).lineLimit(2)
                    if name != account.email { Text(account.email.breakingEmails).font(.text(14, weight: 400)).opacity(0.8).lineLimit(1).truncationMode(.middle) }
                }
                .foregroundStyle(tone.ink)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                AccountFace(account: account, size: 44)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 11)
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .background(tone.block, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name == account.email ? name : "\(name), \(account.email)")
        .accessibilityAction(.default, open)
        .hotReload()
    }
}

private struct SettingEntry: View {
    let symbol: String
    let title: String
    var expired = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.symbol(18, weight: .semibold)).frame(width: 28 * textSize.scale).accessibilityHidden(true)
                Text(title).font(.text(18, weight: 600)).tracking(-0.2).frame(maxWidth: .infinity, alignment: .leading)
                if expired { Circle().fill(Color.nowLine).frame(width: 9, height: 9) }
            }
            .foregroundStyle(Color.cardInk)
            .padding(8)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityValue(expired ? "Sign in again" : "")
        .hotReload()
    }
}
