import SwiftUI

extension Notification {
    @MainActor var keyboardHeight: CGFloat? { keyboard.map { max(0, $0.window - $0.top) } }
    @MainActor var keyboardTop: CGFloat? { keyboard?.top }

    @MainActor private var keyboard: (top: CGFloat, window: CGFloat)? {
        guard let end = userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        return (window.convert(end, from: window.screen.coordinateSpace).minY, window.bounds.height)
    }
}
