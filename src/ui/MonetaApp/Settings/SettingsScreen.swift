import SwiftUI

struct SettingsScreen: View {
    private static let design = Design("Settings", count: 2)
    private static let edge: CGFloat = 18
    private static let letGo: CGFloat = 120

    let close: () -> Void
    @State private var pages: [SettingChoices.Page] = []
    @State private var drag: CGFloat = 0
    @State private var signingOut = false

    var body: some View {
        NavigationStack(path: $pages) {
            choices
                .navigationDestination(for: SettingChoices.Page.self) { page in
                    if page == .calendars {
                        CalendarsView()
                    } else {
                        ScrollView {
                            SettingChoices(page: page, show: show) { pages.removeLast() }
                                .padding(.horizontal, Self.edge)
                                .padding(.vertical, 12)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .calendarPage(page.title)
                    }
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
        .hotReload()
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsList(spread: Self.design.pick == 1, show: show)
                ActionRow(symbol: "rectangle.portrait.and.arrow.right", title: signingOut ? "Signing out…" : "Sign out", busy: signingOut) { askToLeave() }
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
            if eventStore.hasUnsent { warnOfLoss() } else { await endSession() }
        }
    }

    private func askToLeave() {
        popups.ask(PopupQuestion(title: "Sign out of Moneta?", choices: [PopupChoice(title: "Sign out", destructive: true, run: leave)]))
    }

    private func warnOfLoss() {
        popups.ask(PopupQuestion(
            title: "Some changes haven't been sent",
            message: "Google can't be reached. Signing out now loses them.",
            choices: [PopupChoice(title: "Sign out anyway", destructive: true) { Task { await endSession() } }],
            cancel: "Stay") { signingOut = false })
    }

    private func endSession() async {
        if (try? await moneta.backend.signOut()) == nil { eventStore.failure = "Couldn't sign out. Try again." }
        signingOut = false
    }
}
