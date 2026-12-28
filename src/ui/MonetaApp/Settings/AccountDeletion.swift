import SwiftUI

struct AccountDeletion: View {
    @State private var deleting = false
    @State private var asking = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("This deletes your Moneta account, your to-dos and your connections. Your calendars and events stay in Google.")
                .font(.row)
                .foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
            if deleting {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Deleting your account…").font(.row).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 34)
            } else {
                HoldToDelete(wide: .constant(true), name: "account", delete: delete, ask: { asking = true })
                    .padding(.horizontal, 6)
            }
        }
        .animation(.easeOut(duration: 0.15), value: deleting)
        .confirmationDialog("Delete your Moneta account?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete account", role: .destructive, action: delete)
        }
        .alert("Could not delete your account. Try again.", isPresented: $failed) {}
        .hotReload()
    }

    private func delete() {
        deleting = true
        Task {
            do {
                if EventStore.fixture == nil { try await moneta.backend.deleteAccount() } else { try await Task.sleep(for: .seconds(2)) }
            } catch {
                failed = true
            }
            deleting = false
        }
    }
}
