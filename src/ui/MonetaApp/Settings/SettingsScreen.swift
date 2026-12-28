import SwiftUI

struct SettingsScreen: View {
    private static let design = Design("Settings", count: 2)
    private static let edge: CGFloat = 18
    private static let letGo: CGFloat = 120

    let close: () -> Void
    @State private var pages: [SettingChoices.Page] = []
    @State private var drag: CGFloat = 0
    @State private var askingSignOut = false
    @State private var signingOut = false
    @State private var losingChanges = false

    var body: some View {
        NavigationStack(path: $pages) {
            choices
                .navigationDestination(for: SettingChoices.Page.self) { page in
                    ScrollView {
                        SettingChoices(page: page) { pages.removeAll() }
                            .padding(.horizontal, Self.edge)
                            .padding(.vertical, 12)
                    }
                    .calendarPage(page.title)
                }
        }
        .tint(Color.cardInk)
        .overlay(alignment: .leading) {
            if pages.isEmpty { Color.clear.frame(width: Self.edge).contentShape(.rect).gesture(pull).accessibilityHidden(true) }
        }
        .background { Color.canvas.shadow(color: .black.opacity(0.12), radius: 16).ignoresSafeArea() }
        .offset(x: drag)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .task { await accountStore.load() }
        .sensoryFeedback(.selection, trigger: pages)
        .alert("Sign out of Moneta?", isPresented: $askingSignOut) {
            Button("Sign out", role: .destructive, action: leave)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Some changes haven't been sent", isPresented: $losingChanges) {
            Button("Sign out anyway", role: .destructive) { Task { await endSession() } }
            Button("Stay", role: .cancel) { signingOut = false }
        } message: {
            Text("Moneta can't send them right now. Signing out loses them.")
        }
        .hotReload()
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if Self.design.pick == 0 { SettingsList(show: show) } else { SettingsBoard(show: show) }
                ActionRow(symbol: "rectangle.portrait.and.arrow.right", title: signingOut ? "Signing out…" : "Sign out", busy: signingOut) { askingSignOut = true }
                ActionRow(symbol: "trash", title: "Delete account") { show(.deletion) }
                Text("That's all. Back to your day.")
                    .font(.text(13, weight: 500))
                    .foregroundStyle(Color.hint)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 28)
            }
            .padding(.horizontal, Self.edge)
            .padding(.vertical, 12)
        }
        .calendarPage("Settings")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left", action: close) }
            ToolbarItem(placement: .topBarTrailing) { DesignSwitch(only: Self.design) }.sharedBackgroundVisibility(.hidden)
        }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { drag = max(0, $0.translation.width) }
            .onEnded { value in
                if value.translation.width > Self.letGo || value.predictedEndTranslation.width > Self.letGo * 2 { return close() }
                withAnimation(.spring(duration: 0.35)) { drag = 0 }
            }
    }

    private func show(_ page: SettingChoices.Page) { pages.append(page) }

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
