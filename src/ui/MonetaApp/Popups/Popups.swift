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
    private(set) var shown: PopupQuestion?
    private(set) var keyboard: CGFloat = 0
    @ObservationIgnored private var window: UIWindow?

    func ask(_ question: PopupQuestion) {
        dismiss()
        guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = window ?? PopupWindow(windowScene: scene)
        self.window = window
        window.isHidden = false
        window.isUserInteractionEnabled = true
        window.layoutIfNeeded()
        withAnimation(.change) { shown = question }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func dismiss() {
        if let shown { close(then: shown.cancelled) }
    }

    func close(then run: () -> Void) {
        guard shown != nil else { return }
        window?.isUserInteractionEnabled = false
        withAnimation(.fade) { shown = nil } completion: { [self] in
            guard shown == nil else { return }
            window?.isHidden = true
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
        run()
    }

    func followKeyboard(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        withAnimation(.settle) { keyboard = max(0, UIScreen.main.bounds.height - end.minY) }
    }
}

private final class PopupWindow: UIWindow {
    override var canBecomeKey: Bool { false }

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        let host = UIHostingController(rootView: PopupLayer())
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        rootViewController = host
        windowLevel = .alert
        accessibilityViewIsModal = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { return nil }
}
