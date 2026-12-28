import SwiftUI

struct SettingsCard: View {
    private static let design = Design("Settings", names: ["List", "Board"])

    let closed: () -> Void
    @State private var page: SettingChoices.Page?
    @State private var closing = false
    @State private var pageBelow = false
    @State private var pageHeight: CGFloat = 0
    @State private var askingSignOut = false
    @State private var signingOut = false
    @State private var losingChanges = false

    var body: some View {
        Card(closing: closing, paged: page != nil, target: nil, pageHeight: pageHeight, leave: { _ in closing = true }, left: closed) {
            HStack {
                Text("Settings").font(.text(22, weight: 600)).foregroundStyle(Color.cardInk).accessibilityAddTraits(.isHeader)
                Spacer()
                DesignArrow(design: Self.design)
            }
        } rows: {
            if Self.design.pick == 0 { SettingsList(show: show) } else { SettingsBoard(show: show) }
        } actions: {
            VStack(spacing: 0) {
                ActionRow(symbol: "rectangle.portrait.and.arrow.right", title: signingOut ? "Signing out…" : "Sign out", busy: signingOut) { askingSignOut = true }
                ActionRow(symbol: "trash", title: "Delete account") { show(.deletion) }
            }
        } page: { footer in
            if let page {
                SlidingPage(title: page.title, footer: footer, moreBelow: $pageBelow, height: $pageHeight, back: { show(nil) }) {
                    SettingChoices(page: page) { show(nil) }
                }
            }
        }
        .task { await accountStore.load() }
        .sensoryFeedback(.selection, trigger: page)
        .alert("Sign out of Moneta?", isPresented: $askingSignOut) {
            Button("Sign out", role: .destructive, action: leave)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Some changes haven't been sent", isPresented: $losingChanges) {
            Button("Sign out anyway", role: .destructive) { Task { await endSession() } }
            Button("Stay", role: .cancel) { signingOut = false }
        } message: {
            Text("Google can't be reached. Signing out now loses them.")
        }
        .hotReload()
    }

    private func show(_ next: SettingChoices.Page?) {
        withAnimation(.snappy(duration: 0.3)) { page = next }
    }

    private func leave() {
        signingOut = true
        Task {
            await eventStore.finishSending()
            if eventStore.hasUnsent { losingChanges = true } else { await endSession() }
        }
    }

    private func endSession() async {
        if (try? await moneta.backend.signOut()) == nil { eventStore.failure = "Couldn't sign out. Try again." }
        signingOut = false
    }
}
