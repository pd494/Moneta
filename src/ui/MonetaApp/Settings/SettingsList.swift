import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void

    var body: some View {
        Group {
            VStack(spacing: 8) {
                if let account = accountStore.profile { ProfileBlock(account: account) { show(.account(account)) } }
                SettingGroup {
                    SettingEntry(title: "Accounts", expired: expired(accountStore.calendarAccounts)) { show(.accounts) }
                    SettingEntry(title: "Connections", expired: expired(accountStore.accounts.filter { AccountKind.connections.contains($0.kind) })) { show(.connections) }
                }
            }
            SettingGroup {
                if !accountStore.needsCalendar { SettingEntry(title: "Calendars") { show(.calendars) } }
                SettingEntry(title: "Events") { show(.section(.events)) }
                SettingEntry(title: "Alerts") { show(.section(.alerts)) }
                SettingEntry(title: "Dynamic Island") { show(.section(.live)) }
                SettingEntry(title: "Time and week") { show(.section(.time)) }
                SettingEntry(title: "Appearance") { show(.section(.appearance)) }
            }
            Button(action: leave) {
                HStack(spacing: 12) {
                    Text(signingOut ? "Signing out…" : "Sign out").font(.text(20, weight: 600)).tracking(-0.3).foregroundStyle(Color.cardInk).frame(maxWidth: .infinity, alignment: .leading)
                    version
                }
                .settingRow()
                .contentShape(.rect)
            }
            .buttonStyle(RowPress())
            .disabled(signingOut)
        }
        .hotReload()
    }

    private func expired(_ accounts: [Account]) -> Bool { accounts.contains { $0.status == .needsReauth } }

    private var version: some View {
        let app = Bundle.main.infoDictionary ?? [:]
        return Text("Moneta \(app["CFBundleShortVersionString"] as? String ?? "") (\(app["CFBundleVersion"] as? String ?? ""))")
            .font(.text(12, weight: 400, digits: true))
            .foregroundStyle(Color.muted)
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
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name == account.email ? name : "\(name), \(account.email)")
        .accessibilityAction(.default, open)
        .hotReload()
    }
}

private struct SettingEntry: View {
    let title: String
    var expired = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Text(title).font(.text(20, weight: 600)).tracking(-0.3).foregroundStyle(Color.cardInk).frame(maxWidth: .infinity, alignment: .leading)
                if expired { Circle().fill(Color.nowLine).frame(width: 9, height: 9) }
            }
            .padding(8)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityValue(expired ? "Sign in again" : "")
        .hotReload()
    }
}
