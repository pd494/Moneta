import SwiftUI

struct LockedTodos: View {
    let panes: Panes
    @State private var code = ""
    @State private var problem: String?
    @State private var busy = false
    @State private var refusals = 0
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your to-dos are locked").font(.allo(20, weight: 700)).foregroundStyle(Color.cardInk)
                    if !typing || !panes.isSplit {
                        Text("They open by themselves when iCloud Keychain brings the key to this phone. You can also use your recovery code. It's in Settings on your other devices.")
                            .font(.row)
                            .foregroundStyle(Color.muted)
                            .transition(.opacity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        TextField("", text: $code, prompt: Text("Recovery code").font(.row).foregroundStyle(Color.muted), axis: .vertical)
                            .font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.cardInk)
                            .tint(.violet)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .focused($typing)
                            .accessibilityLabel("Recovery code")
                        ReadyButton(title: busy ? "Unlocking…" : "Unlock", ready: !busy && !code.isEmpty, tone: Tone(hex: "#6F63D9"), action: unlock)
                    }
                    .padding(.vertical, 6)
                    .settingRow()
                    .settingCard()
                    if let problem { Caption(problem).transition(.opacity) }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HoldToDelete(wide: .constant(true), verb: "start over", name: "with no to-dos", delete: startOver, ask: askToStartOver).disabled(busy)
                    Caption("No code and no other device? Starting over deletes all your to-dos and categories for good.")
                }
            }
            .padding(.horizontal, TodoList.side)
            .padding(.top, 16)
            .padding(.bottom, TabBar.clearance)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .animation(.fade, value: problem)
        .animation(.fade, value: typing)
        .onChange(of: panes.adding) { _, adding in if adding { start() } else if eventStore.opened?.new != true { typing = false } }
        .onChange(of: typing) { _, typing in panes.adding = typing }
        .onChange(of: code) { _, typed in
            problem = nil
            guard typed.contains(where: \.isNewline) else { return }
            code = typed.filter { !$0.isNewline }
            if !busy, !code.isEmpty { unlock() }
        }
        .sensoryFeedback(.error, trigger: refusals)
        .hotReload()
    }

    private func start() {
        if !panes.shows(.todos) { panes.go(to: .todos) }
        Task { typing = panes.adding }
    }

    private func unlock() {
        run(otherwise: "That code didn't work. Check it and your connection, then try again.") { try await todoStore.unlock(with: code) }
    }

    private func startOver() {
        run(otherwise: "Couldn't start over. Check your connection and try again.") { try await todoStore.startOver() }
    }

    private func askToStartOver() {
        popups.ask(PopupQuestion(
            title: "Start over with no to-dos?",
            message: "This deletes all your to-dos and categories for good.",
            choices: [PopupChoice(title: "Start over", destructive: true, run: startOver)]))
    }

    private func run(otherwise failure: String, _ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            do {
                try await work()
                (typing, panes.adding) = (false, false)
            } catch {
                problem = failure
                refusals += 1
            }
            busy = false
        }
    }
}
