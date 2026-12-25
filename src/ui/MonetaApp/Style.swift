import SwiftUI

@MainActor extension Font {
    static let row = allo(15, weight: 400)
    static let rowValue = allo(15, weight: 600)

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
    static let free = Color(0x1E8E4E)
    static let open = Color(0x2563EB)
    static let nowLine = Color(0xFF3B30)
    static let firstDay = Color.nowLine.opacity(0.15)
    static let cardInk = Color(0x1C1C1E)
    static let canvas = Color(0xFAFAFA)
    static let seam = Color(0xE6E6EB)
    static let gridLine = Color(0xEEEEEE)
    static let muted = Color(light: 0x6E6E73, dark: 0x98989D)
    static let soft = Color(0x8E8E93)
    static let hint = Color(0x9A9AA0)
    static let chipFill = Color(0xF1F1F5)
    static let chipInk = Color(0x3A3A3C)
    static let moreFill = Color.soft.opacity(0.16)
    static let rowOff = Color(0xC2C2C8)
    static let grabber = Color(0xDCDCE0)
}
