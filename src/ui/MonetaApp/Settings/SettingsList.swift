import Moneta
import SwiftUI

struct SettingsList: View {
    let signingOut: Bool
    let show: (SettingChoices.Page) -> Void
    let leave: () -> Void

    var body: some View {
        Group {
            VStack(spacing: 20) {
                if let account = accountStore.profile ?? accountStore.account(.apple) {
                    ProfileBlock(account: account) { show(account.kind.hasCalendars ? .account(account) : .accounts) }
                }
                SettingGroup(inset: SettingIcon.textStart) {
                    SettingEntry(symbol: "person.2.fill", title: "Accounts", expired: expired(accountStore.calendarAccounts)) { show(.accounts) }
                    SettingEntry(symbol: "puzzlepiece.extension.fill", title: "Connections", expired: expired(accountStore.accounts.filter { AccountKind.connections.contains($0.kind) })) { show(.connections) }
                }
            }
            SettingGroup(inset: SettingIcon.textStart) {
                if !accountStore.needsCalendar { SettingEntry(symbol: "calendar", title: "Calendars") { show(.calendars) } }
                SettingEntry(symbol: "plus.square.fill", title: "Events") { show(.section(.events)) }
                SettingEntry(symbol: "bell.fill", title: "Alerts") { show(.section(.alerts)) }
                SettingEntry(symbol: "capsule.fill", title: "Dynamic Island") { show(.section(.live)) }
                SettingEntry(symbol: "clock.fill", title: "Time and week") { show(.section(.time)) }
                SettingEntry(symbol: "circle.lefthalf.filled", title: "Appearance") { show(.section(.appearance)) }
            }
            VStack(spacing: 10) {
                Button(action: leave) {
                    SettingButton(title: demoMode.on ? "Leave the demo" : signingOut ? "Signing out…" : "Sign out", weight: .quiet) {
                        Image(systemName: "rectangle.portrait.and.arrow.right.fill").font(.symbol(15, weight: .semibold))
                    }
                }
                .buttonStyle(PressStyle())
                .disabled(signingOut)
                VStack(spacing: 0) {
                    version
                    HStack(spacing: 4) {
                        page("Privacy", at: "privacy")
                        page("Support", at: "support")
                    }
                }
            }
        }
        .hotReload()
    }

    private func expired(_ accounts: [Account]) -> Bool { accounts.contains { $0.status == .needsReauth } }

    private func page(_ title: String, at path: String) -> some View {
        Link(destination: server.appending(path: path)) {
            Text(title)
                .font(.text(13, weight: 600))
                .foregroundStyle(Color.violetInk)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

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
            .background(tone.block, in: .rect(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, 4)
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
                Image(systemName: symbol).font(.symbol(symbol == "capsule.fill" ? 14 : 18, weight: .semibold)).foregroundStyle(Color.violetInk).frame(width: 28 * textSize.scale).accessibilityHidden(true)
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
