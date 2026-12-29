import AuthenticationServices
import Moneta
import SwiftUI

struct AccountsPage: View {
    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            SettingGroup {
                if accountStore.account(.apple) != nil { apple }
                ForEach(accountStore.calendarAccounts) { account in
                    AccountRow(account: account, open: { show(.account(account)) }) { AccountFace(account: account, size: SettingIcon.size) }
                }
            }
            SettingGroup {
                ForEach(AccountKind.withCalendars, id: \.self, content: add)
            }
            SettingCard(footer: accountStore.needsCalendar ? nil : "Your calendars and events stay in Google and Outlook.") {
                Button { show(.deletion) } label: {
                    Text("Delete account")
                        .font(.rowValue)
                        .foregroundStyle(Color.nowLine)
                        .frame(maxWidth: .infinity)
                        .settingRow()
                        .contentShape(.rect)
                }
                .buttonStyle(RowPress())
            }
        }
        .hotReload()
    }

    private var apple: some View {
        HStack(spacing: 14) {
            Image(systemName: "apple.logo")
                .font(.symbol(15, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .frame(width: SettingIcon.size, height: SettingIcon.size)
                .background(Color.chipFill, in: .circle)
                .accessibilityHidden(true)
            SettingWords(title: "Using Sign in with Apple")
            Spacer(minLength: 0)
        }
        .settingRow()
    }

    private func add(_ kind: AccountKind) -> some View {
        Button { Task { await accountStore.link(kind, with: browser) } } label: {
            SettingAdd(title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account")
        }
        .buttonStyle(RowPress())
        .disabled(accountStore.linking != nil)
    }
}

struct ConnectionsPage: View {
    private static let mark: CGFloat = 26

    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        SettingGroup {
            ForEach(AccountKind.connections, id: \.self, content: provider)
            if healthStore.available { health }
        }
        .hotReload()
    }

    private var health: some View {
        Button { show(.health) } label: {
            HStack(spacing: 14) {
                Image(systemName: "heart.fill").font(.symbol(20, weight: .bold)).foregroundStyle(Color.nowLine).frame(width: SettingIcon.size).accessibilityHidden(true)
                SettingWords(title: SettingChoices.Page.health.title).frame(maxWidth: .infinity, alignment: .leading)
                SettingArrow()
            }
            .settingRow()
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
    }

    @ViewBuilder private func provider(_ kind: AccountKind) -> some View {
        if let account = accountStore.account(kind) {
            AccountRow(account: account, open: { show(.account(account)) }) { ConnectionMark(kind: kind, size: Self.mark * textSize.scale).frame(width: SettingIcon.size) }
        } else {
            Button { Task { await accountStore.link(kind, with: browser) } } label: {
                HStack(spacing: 14) {
                    ConnectionMark(kind: kind, size: Self.mark * textSize.scale).frame(width: SettingIcon.size)
                    SettingWords(title: kind.name, note: kind == .zoom ? "A new link for each event" : "Your issues as to-dos").frame(maxWidth: .infinity, alignment: .leading)
                    Text(accountStore.linking == kind ? "Connecting…" : "Connect").pill(.violetInk)
                }
                .settingRow()
                .contentShape(.rect)
            }
            .buttonStyle(RowPress())
            .disabled(accountStore.linking != nil)
        }
    }
}

extension AccountKind {
    @MainActor static let connections = IssueStore.providers + [zoom]
}

struct ConnectionMark: View {
    let kind: AccountKind
    let size: CGFloat

    var body: some View {
        if kind == .zoom {
            Image(systemName: "video.fill")
                .font(.system(size: size * 0.7, weight: .semibold))
                .foregroundStyle(Color(light: 0x0B5CFF, dark: 0x5C93FF))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            SourceMark(source: kind == .github ? .issue : .linear, size: size)
        }
    }
}

private struct AccountRow<Leading: View>: View {
    let account: Account
    let open: () -> Void
    @ViewBuilder let leading: Leading

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    AccountWords(account: account)
                    if account.status == .needsReauth { Text("Needs a new sign-in").font(.text(13, weight: 600)).foregroundStyle(Color.nowLine) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingArrow()
            }
            .settingRow()
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }
}

struct AccountWords: View {
    let account: Account

    var body: some View {
        let name = account.kind.hasCalendars ? contactBook.name(of: account.guest) : account.kind.name
        SettingWords(title: name, note: name == account.email ? nil : account.email)
            .lineLimit(textSize.isLarge ? 2 : 1)
            .truncationMode(.middle)
            .hotReload()
    }
}
