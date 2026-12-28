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
        self.init(light: Color(light), dark: Color(dark))
    }

    init(light: Color, dark: Color) {
        let (light, dark) = (UIColor(light), UIColor(dark))
        self.init(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    static let violet = Color(light: 0x6F63D9, dark: 0x5F54C4)
    static let violetInk = Color(light: 0x6F63D9, dark: 0x9D93F5)
    static let violetWash = Color(light: Color(0x6F63D9).opacity(0.1), dark: Color(0x9D93F5).opacity(0.14))
    static let paleViolet = Color(light: 0xDCD7FB, dark: 0x37325F)
    static let paleGray = Color(light: 0xE3E3E3, dark: 0x44444D)
    static let free = Color(light: 0x1B8045, dark: 0x45C07A)
    static let busy = Color(light: 0xD70015, dark: 0xFF6961)
    static let nowLine = Color(light: 0xFF3B30, dark: 0xFF5A50)
    static let firstDay = Color.nowLine.opacity(0.15)
    static let darkInk = Color(0x1C1C1E)
    static let darkCanvas = Color(0x141417)
    static let cardInk = Color(light: darkInk, dark: Color(0xF2F2F4))
    static let card = Color(light: 0xFFFFFF, dark: 0x1C1C21)
    static let raised = Color(light: 0xFFFFFF, dark: 0x2B2B32)
    static let canvas = Color(light: Color(0xFCFAFA), dark: darkCanvas)
    static let ground = Color(light: Color(0xF1F0F4), dark: darkCanvas)
    static let scrim = Color(light: .black.opacity(0.14), dark: .black.opacity(0.5))
    static let gridLine = Color(light: 0xEEEEEE, dark: 0x27272C)
    static let hairline = Color(light: Color(0xEEEEEE), dark: .white.opacity(0.085))
    static let muted = Color(light: 0x6E6E73, dark: 0xACACB0)
    static let soft = Color(0x8E8E93)
    static let chipFill = Color(light: 0xF1F1F5, dark: 0x3B3B44)
    static let chipInk = Color(light: 0x3A3A3C, dark: 0xD6D6DA)
    static let moreFill = Color.soft.opacity(0.16)
    static let rowOff = Color(light: 0xC2C2C8, dark: 0x606066)
    static let grabber = Color(light: 0xDCDCE0, dark: 0x545456)
}

extension View {
    func rim(_ shape: some InsettableShape) -> some View {
        overlay {
            shape
                .strokeBorder(LinearGradient(colors: [Color(light: .clear, dark: .white.opacity(0.16)), Color(light: .clear, dark: .white.opacity(0.04))], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
    }
}

extension Animation {
    static let press = spring(duration: 0.12)
    static let fade = easeOut(duration: 0.18)
    static let follow = timingCurve(0.32, 0.72, 0, 1, duration: 0.16)
    static let change = snappy(duration: 0.24)
    static let settle = spring(duration: 0.344)
    static let pop = spring(duration: 0.28, bounce: 0.3)
}
