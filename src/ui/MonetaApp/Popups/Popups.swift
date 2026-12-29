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
    static let menus = Design("Menu", count: 2)

    private(set) var shown: Popup?
    private(set) var keyboard: CGFloat = 0
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var safeArea = UIEdgeInsets.zero
    @ObservationIgnored private var room = CGSize.zero

    var edges: EdgeInsets { EdgeInsets(top: safeArea.top, leading: safeArea.left, bottom: max(keyboard, safeArea.bottom), trailing: safeArea.right) }

    func ask(_ question: PopupQuestion) { show(.question(question)) }

    func open(_ groups: [[PopupChoice]], from anchor: CGRect) { show(.menu(groups, from: anchor)) }

    func dismiss() {
        if case .question(let question) = shown { close(then: question.cancelled) } else { close() }
    }

    func close(then run: () -> Void = {}) {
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
        guard let height = note.keyboardHeight else { return }
        withAnimation(.settle) { keyboard = height }
    }

    func resized(to size: CGSize) {
        if size != room { dismiss() }
    }

    private func show(_ popup: Popup) {
        dismiss()
        guard let scene = UIApplication.shared.connectedScenes.lazy.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = window ?? PopupWindow(windowScene: scene)
        self.window = window
        safeArea = scene.keyWindow?.safeAreaInsets ?? .zero
        window.isHidden = false
        window.isUserInteractionEnabled = true
        window.layoutIfNeeded()
        room = window.bounds.size
        withAnimation(.change) { shown = popup }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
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
