import SwiftUI

struct SettingsCard: View {
    private static let design = Design("Settings", count: 2)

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
                Text("Settings").font(.allo(22, weight: 600)).foregroundStyle(Color.cardInk).accessibilityAddTraits(.isHeader)
                Spacer()
                DesignSwitch(only: Self.design)
            }
        } rows: {
            if Self.design.pick == 0 { SettingsList(show: show) } else { SettingsBoard(show: show) }
        } actions: {
            signOut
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

    private var signOut: some View {
        Button { askingSignOut = true } label: {
            HStack(spacing: 12) {
                SettingSymbol(name: "rectangle.portrait.and.arrow.right").frame(width: 36)
                Text(signingOut ? "Signing out…" : "Sign out").font(.row).foregroundStyle(Color.cardInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .disabled(signingOut)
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
