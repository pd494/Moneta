import SwiftUI

@MainActor extension Font {
    private static var allos: [[CGFloat]: Font] = [:]

    static func allo(_ size: CGFloat, weight: CGFloat) -> Font {
        if let font = allos[[size, weight]] { return font }
        let axes: [UInt32: CGFloat] = [0x7767_6874: weight, 0x6F70_737A: min(max(size, 9), 32)]
        let descriptor = UIFontDescriptor(fontAttributes: [
            .family: "Allo Variable",
            UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
        ])
        let font = Font(UIFont(descriptor: descriptor, size: size) as CTFont)
        allos[[size, weight]] = font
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
    static let muted = Color(light: 0x6E6E73, dark: 0x98989D)
}
