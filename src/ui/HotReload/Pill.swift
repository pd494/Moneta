import UIKit

private var pill: UIWindow?

/// Draws every view again, so UIKit parts pick up new code as well.
@MainActor public func refreshWindows() {
    for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        for window in scene.windows where window !== pill {
            dirty(window)
            window.rootViewController.map(update)
        }
    }
}

@MainActor private func dirty(_ view: UIView) {
    view.setNeedsLayout()
    view.setNeedsDisplay()
    view.subviews.forEach(dirty)
}

@MainActor private func update(_ controller: UIViewController) {
    controller.setNeedsUpdateProperties()
    controller.children.forEach(update)
    controller.presentedViewController.map(update)
}

@MainActor public func show(_ text: String) {
    guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
    let window = pill ?? UIWindow(windowScene: scene)
    pill = window
    window.windowLevel = .statusBar + 1
    window.isUserInteractionEnabled = false
    let label = window.subviews.first as? UILabel ?? UILabel()
    label.text = text
    label.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    label.textColor = .white
    label.textAlignment = .center
    label.backgroundColor = UIColor.black.withAlphaComponent(0.8)
    label.layer.cornerRadius = 14
    label.clipsToBounds = true
    let size = label.sizeThatFits(CGSize(width: scene.screen.bounds.width - 40, height: 28))
    window.frame = CGRect(x: (scene.screen.bounds.width - size.width - 24) / 2, y: scene.windows.first?.safeAreaInsets.top ?? 54, width: size.width + 24, height: 28)
    label.frame = window.bounds
    window.addSubview(label)
    window.isHidden = false
    let shown = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        if label.text == shown { window.isHidden = true }
    }
}
