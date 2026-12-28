import Moneta
import SwiftUI

struct ConnectCalendar: View {
    @Environment(\.webAuthenticationSession) private var browser

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 0)
                choices
            }
            VStack(alignment: .leading, spacing: 0) {
                title
                HStack(spacing: 8) { choices }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: accountStore.wantsCalendar) { _, wanted in if wanted { ask() } }
        .hotReload()
    }

    private var title: some View {
        Text("Connect a calendar").font(.text(15, weight: 600)).foregroundStyle(Color.cardInk).fixedSize()
    }

    private var choices: some View {
        ForEach(AccountKind.withCalendars, id: \.self) { kind in
            Button { connect(kind) } label: {
                Text(accountStore.linking == kind ? "Connecting…" : kind.name)
                    .pill(.violetInk, fill: .violet.opacity(0.1))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Connect \(kind.name)")
        }
        .disabled(accountStore.linking != nil)
    }

    private func ask() {
        accountStore.wantsCalendar = false
        popups.ask(PopupQuestion(
            title: "Where should your events go?",
            message: "Moneta keeps events in your own calendar. To-dos work without one.",
            choices: AccountKind.withCalendars.map { kind in PopupChoice(title: "Connect \(kind.name)") { connect(kind) } },
            cancel: "Not now"))
    }

    private func connect(_ kind: AccountKind) {
        Task { await accountStore.link(kind, with: browser) }
    }
}
