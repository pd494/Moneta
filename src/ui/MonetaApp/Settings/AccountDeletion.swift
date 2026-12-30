import SwiftUI

struct AccountDeletion: View {
    @State private var deleting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Deletes your account and to-dos. Your calendars stay in Google and Outlook.")
                .font(.row)
                .foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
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
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.fade, value: deleting)
        .hotReload()
    }

    private func ask() {
        popups.ask(PopupQuestion(title: "Delete your Moneta account?", choices: [PopupChoice(title: "Delete account", destructive: true, run: delete)]))
    }

    private func delete() {
        deleting = true
        let visit = demoMode.visit
        Task {
            do {
                if EventStore.fixture == nil { try await moneta.backend.deleteAccount() } else { try await Task.sleep(for: .seconds(2)) }
                if demoMode.on, demoMode.visit == visit { demoMode.stop() }
            } catch {
                eventStore.failure = "Couldn't delete your account. Try again."
            }
            deleting = false
        }
    }
}
