import SwiftUI

@MainActor extension Font {
    static func allo(_ size: CGFloat, weight: CGFloat, digits: Bool = false) -> Font {
        Font(UIFont.allo(size, weight: weight, digits: digits) as CTFont)
    }
}

@MainActor extension UIFont {
    private static var allos: [[CGFloat]: UIFont] = [:]

    static func allo(_ size: CGFloat, weight: CGFloat, digits: Bool = false) -> UIFont {
        if let font = allos[[size, weight, digits ? 1 : 0]] { return font }
        let axes: [UInt32: CGFloat] = [0x7767_6874: weight, 0x6F70_737A: min(max(size, 9), 32)]
        var descriptor = UIFontDescriptor(fontAttributes: [
            .family: "Allo Variable",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
        ])
        if digits {
            descriptor = descriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]])
        }
        let font = UIFont(descriptor: descriptor, size: size)
        allos[[size, weight, digits ? 1 : 0]] = font
        return font
    }
}

extension Color {
    init(_ hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(dark)) : UIColor(Color(light)) })
    }

    static let violet = Color(light: 0x6F63D9, dark: 0x4B3FA8)
    static let nowLine = Color(0xFF3B30)
    static let firstDay = Color.nowLine.opacity(0.15)
    static let cardInk = Color(0x1C1C1E)
    static let canvas = Color(0xFAFAFA)
    static let gridLine = Color(0xEEEEEE)
    static let muted = Color(light: 0x6E6E73, dark: 0x98989D)
    static let soft = Color(0x8E8E93)
    static let field = Color(0xF4F4F7)
    static let button = Color(0xF3F3F6)
    static let violetWash = Color(0xF1F0FB)
    static let violetRow = Color(0xF4F3FD)
    static let deepViolet = Color(0x4B3FA8)
    static let timeInk = Color(0x3A3A3C)
    static let rowIcon = Color(0x636366)
    static let hairline = Color(0xF2F2F5)
    static let hint = Color(0xB4B4B9)
    static let arrow = Color(0xA9A9AE)
}
