import SwiftUI

struct SettingsScreen: View {
    private static let edge: CGFloat = 16
    private static let letGo: CGFloat = 120

    let close: () -> Void
    @State private var pages: [SettingChoices.Page] = []
    @State private var drag: CGFloat = 0
    @State private var signingOut = false
    @State private var everywhere = false

    var body: some View {
        NavigationStack(path: $pages) {
            choices
                .navigationDestination(for: SettingChoices.Page.self) { page in
                    if page == .calendars {
                        CalendarsView()
                    } else {
                        SettingPage(title: page.title) { SettingChoices(page: page, show: show, leaveEverywhere: askToLeaveEverywhere) { pages.removeLast() } }
                            .scrollDismissesKeyboard(.interactively)
                    }
                }
        }
        .tint(Color.cardInk)
        .overlay(alignment: .leading) {
            if pages.isEmpty { Color.clear.frame(width: Self.edge).contentShape(.rect).gesture(pull).accessibilityHidden(true) }
        }
        .background { Color.grouped.shadow(color: .black.opacity(0.12), radius: 16).ignoresSafeArea() }
        .offset(x: drag)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .task { await accountStore.load() }
        .sensoryFeedback(.selection, trigger: pages)
        .hotReload()
    }

    private var choices: some View {
        SettingPage(title: "Settings") { SettingsList(signingOut: signingOut, show: show, leave: askToLeave) }
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left", action: close) } }
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { drag = max(0, $0.translation.width) }
            .onEnded { value in
                if value.translation.width > Self.letGo || value.predictedEndTranslation.width > Self.letGo * 2 { return close() }
                withAnimation(.settle) { drag = 0 }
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
        everywhere = false
        popups.ask(PopupQuestion(title: "Sign out of Moneta?", choices: [PopupChoice(title: "Sign out", destructive: true, run: leave)]))
    }

    private func askToLeaveEverywhere() {
        popups.ask(PopupQuestion(
            title: "Sign out everywhere?",
            message: "Signs out every device and disconnects AI apps.",
            choices: [PopupChoice(title: "Sign out everywhere", destructive: true) { everywhere = true; leave() }]))
    }

    private func warnOfLoss() {
        popups.ask(PopupQuestion(
            title: "Some changes haven't been sent",
            message: "Moneta can't send them right now. Signing out loses them.",
            choices: [PopupChoice(title: "Sign out anyway", destructive: true) { Task { await endSession() } }],
            cancel: "Stay") { signingOut = false })
    }

    private func endSession() async {
        do {
            if everywhere { try await moneta.backend.signOutEverywhere() } else { try await moneta.backend.signOut() }
        } catch {
            eventStore.failure = "Couldn't sign out. Try again."
        }
        signingOut = false
    }
}
