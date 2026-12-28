import AuthenticationServices
import Moneta
import SwiftUI

struct AccountsPage: View {
    private static let face: CGFloat = 40

    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            SettingGroup(inset: 30 + Self.face) {
                ForEach(accountStore.calendarAccounts) { account in
                    AccountRow(account: account, open: { show(.account(account)) }) { AccountFace(account: account, size: Self.face) }
                }
            }
            SettingGroup(inset: 30 + CalendarCheck.size) {
                ForEach(AccountKind.withCalendars, id: \.self, content: add)
            }
            SettingCard(footer: "Your calendars and events stay in Google and Outlook.") {
                Button { show(.deletion) } label: {
                    Text("Delete account")
                        .font(.text(16, weight: 600))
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

    private func add(_ kind: AccountKind) -> some View {
        Button { Task { await accountStore.link(kind, with: browser) } } label: {
            HStack(spacing: 14) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(Color.violetInk)
                    .frame(width: CalendarCheck.size, height: CalendarCheck.size)
                    .background(Color.paleViolet, in: .rect(cornerRadius: CalendarCheck.corner, style: .continuous))
                SettingWords(title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account")
                Spacer(minLength: 0)
            }
            .settingRow()
            .contentShape(.rect)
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
        SettingGroup(inset: 30 + Self.mark) { ForEach(IssueStore.providers, id: \.self, content: provider) }.hotReload()
    }

    @ViewBuilder private func provider(_ kind: AccountKind) -> some View {
        if let account = accountStore.account(kind) {
            AccountRow(account: account, open: { show(.account(account)) }) { mark(kind) }
        } else {
            Button { Task { await accountStore.link(kind, with: browser) } } label: {
                HStack(spacing: 14) {
                    mark(kind)
                    SettingWords(title: kind.name, note: "Your issues as to-dos").frame(maxWidth: .infinity, alignment: .leading)
                    Text(accountStore.linking == kind ? "Connecting…" : "Connect").pill(.violetInk)
                }
                .settingRow()
                .contentShape(.rect)
            }
            .buttonStyle(RowPress())
            .disabled(accountStore.linking != nil)
        }
    }

    private func mark(_ kind: AccountKind) -> some View { ConnectionMark(kind: kind, size: Self.mark) }
}

struct ConnectionMark: View {
    let kind: AccountKind
    let size: CGFloat

    var body: some View {
        SourceMark(source: kind == .github ? .issue : .linear, size: size).hotReload()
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
                Image(systemName: "chevron.right").font(.symbol(12, weight: .bold)).foregroundStyle(Color.soft)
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
            .lineLimit(1)
            .truncationMode(.middle)
            .hotReload()
    }
}
