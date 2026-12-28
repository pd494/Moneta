import SwiftUI

@MainActor let popups = Popups()

struct PopupChoice: Identifiable {
    let id = UUID()
    let title: String
    var symbol: String?
    var on = false
    var destructive = false
    let run: () -> Void
}

struct PopupQuestion {
    let title: String
    var message: String?
    let choices: [PopupChoice]
    var cancel = "Cancel"
    var cancelled: () -> Void = {}
}

@MainActor @Observable final class Popups {
    enum Popup {
        case question(PopupQuestion)
        case menu([[PopupChoice]], from: CGRect)
    }

    static let design = Design("Pop-up", count: 2)
    private static let leaving = Animation.easeOut(duration: 0.15)

    private(set) var shown: Popup?
    private(set) var keyboard: CGFloat = 0
    @ObservationIgnored private var window: UIWindow?

    func ask(_ question: PopupQuestion) { show(.question(question), .spring(duration: 0.3, bounce: 0.12)) }

    func open(_ groups: [[PopupChoice]], from anchor: CGRect) { show(.menu(groups, from: anchor), .spring(duration: 0.22, bounce: 0.1)) }

    func dismiss() {
        if case .question(let question) = shown { close(then: question.cancelled) } else { close() }
    }

    func close(then run: () -> Void = {}) {
        guard shown != nil else { return }
        window?.isUserInteractionEnabled = false
        withAnimation(Self.leaving) { shown = nil } completion: { [self] in
            guard shown == nil else { return }
            window?.isHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        run()
    }

    func followKeyboard(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        withAnimation(.spring(duration: 0.344, bounce: 0)) { keyboard = max(0, UIScreen.main.bounds.height - end.minY) }
    }

    private func show(_ popup: Popup, _ motion: Animation) {
        dismiss()
        guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = window ?? PopupWindow(windowScene: scene)
        self.window = window
        window.isHidden = false
        window.isUserInteractionEnabled = true
        window.layoutIfNeeded()
        withAnimation(motion) { shown = popup }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

private final class PopupWindow: UIWindow {
    override var canBecomeKey: Bool { false }

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        let host = UIHostingController(rootView: PopupLayer())
        host.view.backgroundColor = .clear
        rootViewController = host
        windowLevel = .alert
        accessibilityViewIsModal = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { return nil }
}
