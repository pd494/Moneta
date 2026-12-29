import SwiftUI

@MainActor let textSize = TextSize()

@MainActor @Observable final class TextSize {
    private static let largest: CGFloat = 1.5

    private(set) var scale = TextSize.current

    var isLarge: Bool { scale > 1.15 }

    func update() {
        let current = Self.current
        if scale != current { scale = current }
    }

    private static var current: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIApplication.shared.preferredContentSizeCategory)
        return min(UIFontMetrics.default.scaledValue(for: 100, compatibleWith: traits) / 100, largest)
    }
}

@MainActor extension Font {
    static var row: Font { text(15, weight: 400) }
    static var rowValue: Font { text(15, weight: 600) }

    static func symbol(_ size: CGFloat, weight: Weight) -> Font { .system(size: size * textSize.scale, weight: weight) }

    static func text(_ size: CGFloat, weight: CGFloat, digits: Bool = false) -> Font {
        Font(UIFont.text(size, weight: weight, digits: digits) as CTFont)
    }
}

@MainActor extension UIFont {
    static func text(_ size: CGFloat, weight: CGFloat, digits: Bool = false) -> UIFont {
        allo(size * textSize.scale, weight: weight, digits: digits)
    }
}
