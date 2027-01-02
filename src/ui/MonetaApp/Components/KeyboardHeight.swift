import GameController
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

// Remembers how tall the keyboard was in a window of this size, so a card can open right above it instead of waiting for it.
@MainActor enum Keyboard {
    private static let key = "keyboardHeights"

    private static var heights = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]

    static func usual(in space: CGFloat) -> CGFloat { remembered > 0 ? remembered : space * 0.38 }

    static var expected: CGFloat { GCKeyboard.coalesced == nil ? remembered : 0 }

    private static var remembered: CGFloat { heights[window ?? ""].map { CGFloat($0) } ?? 0 }

    static func remember(_ height: CGFloat) {
        guard let window, height != remembered else { return }
        heights[window] = Double(height)
        UserDefaults.standard.set(heights, forKey: key)
    }

    private static var window: String? {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.size }.first.map { "\(Int($0.width))x\(Int($0.height))" }
    }
}
