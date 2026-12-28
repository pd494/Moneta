import UIKit

@MainActor enum ShareSheet {
    static func show(_ text: String) {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.rootViewController?.present(UIActivityViewController(activityItems: [text], applicationActivities: nil), animated: true)
    }
}
