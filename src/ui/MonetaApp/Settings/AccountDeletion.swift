import SwiftUI

struct AccountDeletion: View {
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("This deletes your Moneta account, your to-dos and your connections. Your calendars and events stay in Google and Outlook.")
                .font(.row)
                .foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if deleting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Deleting your account…").font(.row).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 34)
            } else {
                HoldToDelete(wide: .constant(true), name: "account", delete: delete, ask: ask)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingCard()
        .animation(.easeOut(duration: 0.15), value: deleting)
        .hotReload()
    }

    private func ask() {
        popups.ask(PopupQuestion(title: "Delete your Moneta account?", choices: [PopupChoice(title: "Delete account", destructive: true, run: delete)]))
    }

    private func delete() {
        deleting = true
        Task {
            do {
                if EventStore.fixture == nil { try await moneta.backend.deleteAccount() } else { try await Task.sleep(for: .seconds(2)) }
            } catch {
                eventStore.failure = "Couldn't delete your account. Try again."
            }
            deleting = false
        }
    }
}
