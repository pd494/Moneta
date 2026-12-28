import SwiftUI

extension Notification {
    @MainActor var keyboardHeight: CGFloat? {
        guard let end = userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        return max(0, window.bounds.height - window.convert(end, from: window.screen.coordinateSpace).minY)
    }
}
