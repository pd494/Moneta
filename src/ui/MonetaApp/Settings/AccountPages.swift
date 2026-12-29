import AuthenticationServices
import Moneta
import SwiftUI

struct AccountsPage: View {
    let show: (SettingChoices.Page) -> Void
    let leaveEverywhere: () -> Void
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        Group {
            if accountStore.account(.apple) != nil || !accountStore.calendarAccounts.isEmpty {
                SettingGroup(inset: SettingIcon.textStart) {
                    if accountStore.account(.apple) != nil { apple }
                    ForEach(accountStore.calendarAccounts) { account in
                        AccountRow(account: account, open: { show(.account(account)) }) { AccountFace(account: account, size: SettingIcon.size) }
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(AccountKind.withCalendars, id: \.self, content: add)
            }
            PhoneSources()
            SettingCard {
                SettingAction(title: "Sign out everywhere", run: leaveEverywhere)
            }
            SettingCard {
                Button { show(.deletion) } label: {
                    Text("Delete account")
                        .font(.rowValue)
                        .foregroundStyle(Color.nowLine)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingRow()
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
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
            SettingWords(title: "Signed in with Apple")
            Spacer(minLength: 0)
        }
        .settingRow()
    }

    private func add(_ kind: AccountKind) -> some View {
        Button { Task { await accountStore.link(kind, with: browser) } } label: {
            SettingButton(title: accountStore.linking == kind ? "Adding account…" : "Add \(kind.name) account") {
                if kind == .google { Text("G").font(.text(18, weight: 800)) } else { Image(systemName: "envelope.fill").font(.symbol(15, weight: .semibold)) }
            }
        }
        .buttonStyle(PressStyle())
        .disabled(accountStore.linking != nil)
    }
}

struct ConnectionsPage: View {
    private static let mark: CGFloat = 26

    let show: (SettingChoices.Page) -> Void
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingGroup {
            ForEach(AccountKind.connections, id: \.self, content: provider)
            if healthStore.available { health }
            reminders
            if phoneReminders.on && phoneReminders.denied {
                SettingLink(title: "Moneta can't see them", value: "Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            }
        }
        .animation(.change, value: phoneReminders.denied)
        AgentAppList()
            .hotReload()
    }

    private var reminders: some View {
        HStack(spacing: 14) {
            Image(systemName: "checklist").font(.symbol(18, weight: .bold)).foregroundStyle(Color.violetInk).frame(width: SettingIcon.size).accessibilityHidden(true)
            Toggle(isOn: Binding { phoneReminders.on } set: { phoneReminders.show($0) }) { SettingWords(title: "Apple Reminders") }
                .settingSwitch()
        }
        .settingRow()
        .sensoryFeedback(.selection, trigger: phoneReminders.on)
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
            AccountRow(account: account, open: { show(.account(account)) }) { ConnectionMark(size: Self.mark * textSize.scale).frame(width: SettingIcon.size) }
        } else {
            Button { Task { await accountStore.link(kind, with: browser) } } label: {
                HStack(spacing: 14) {
                    ConnectionMark(size: Self.mark * textSize.scale).frame(width: SettingIcon.size)
                    SettingWords(title: kind.name).frame(maxWidth: .infinity, alignment: .leading)
                    Text(accountStore.linking == kind ? "Connecting…" : "Connect").pill(.white, fill: .violet)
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
    @MainActor static let connections = [zoom]
}

struct ConnectionMark: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "video.fill")
            .font(.system(size: size * 0.7, weight: .semibold))
            .foregroundStyle(Color(light: 0x0B5CFF, dark: 0x5C93FF))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct AgentAppList: View {
    @State private var apps: [AgentApp] = []

    var body: some View {
        VStack(spacing: 0) {
            if !apps.isEmpty {
                SettingGroup("AI apps") { ForEach(apps, content: row) }
            }
        }
        .task {
            guard EventStore.fixture == nil else { return }
            apps = (try? await moneta.backend.agentApps()) ?? []
        }
        .hotReload()
    }

    private func row(_ app: AgentApp) -> some View {
        Button {
            popups.ask(PopupQuestion(title: "Disconnect \(app.name)?", choices: [PopupChoice(title: "Disconnect", destructive: true) { disconnect(app) }]))
        } label: {
            HStack(spacing: 14) {
                SettingWords(title: app.name).frame(maxWidth: .infinity, alignment: .leading)
                Text("Disconnect").pill(.violetInk, fill: .violetWash)
            }
            .settingRow()
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
    }

    private func disconnect(_ app: AgentApp) {
        Task {
            do {
                try await moneta.backend.disconnect(agentApp: app.id)
                apps.removeAll { $0.id == app.id }
            } catch {
                eventStore.failure = "Couldn't disconnect \(app.name)."
            }
        }
    }
}

private struct PhoneSources: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingGroup {
            SettingSwitch(title: "Apple calendars", note: "View only", on: Binding { phoneCalendars.on } set: { phoneCalendars.show($0) })
            if phoneCalendars.on && phoneCalendars.denied {
                SettingLink(title: "Moneta can't see them", value: "Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            }
        }
        .animation(.change, value: phoneCalendars.denied)
        .hotReload()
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
                    if account.status == .needsReauth { Text("Sign in again").font(.text(13, weight: 600)).foregroundStyle(Color.nowLine) }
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
