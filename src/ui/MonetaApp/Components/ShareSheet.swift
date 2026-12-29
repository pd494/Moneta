import UIKit

@MainActor enum ShareSheet {
    static func show(_ text: String) {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(UIActivityViewController(activityItems: [text], applicationActivities: nil), animated: true)
    }
}
