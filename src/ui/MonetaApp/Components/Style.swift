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
        self.init(UIColor { ($0.userInterfaceStyle == .dark ? dark : light).resolvedColor(with: $0) })
    }

    private static func live(_ name: String = #function, light: UInt32, dark: UInt32) -> Color {
        live(name, light: Color(light), dark: Color(dark))
    }

    private static func live(_ name: String = #function, light: @autoclosure () -> Color, dark: @autoclosure () -> Color) -> Color {
        liveDesign.color(name, light: light, dark: dark)
    }

    static var violet: Color { live(light: 0x6F63D9, dark: 0x5F54C4) }
    static var violetInk: Color { live(light: 0x6F63D9, dark: 0x9D93F5) }
    static var violetWash: Color { live(light: Color(0x6F63D9).opacity(0.1), dark: Color(0x9D93F5).opacity(0.14)) }
    static var paleViolet: Color { live(light: 0xDCD7FB, dark: 0x37325F) }
    static var paleGray: Color { live(light: 0xE3E3E3, dark: 0x44444D) }
    static var free: Color { live(light: 0x1B8045, dark: 0x45C07A) }
    static var busy: Color { live(light: 0xD70015, dark: 0xFF6961) }
    static var nowLine: Color { live(light: 0xFF3B30, dark: 0xFF5A50) }
    static var firstDay: Color { nowLine.opacity(0.15) }
    static var darkInk: Color { live(light: 0x1C1C1E, dark: 0x1C1C1E) }
    static var darkCanvas: Color { live(light: 0x0D0D0F, dark: 0x0D0D0F) }
    static var cardInk: Color { live(light: darkInk, dark: Color(0xF2F2F4)) }
    static var card: Color { live(light: 0xFFFFFF, dark: 0x17171B) }
    static var raised: Color { live(light: 0xFFFFFF, dark: 0x25252B) }
    static var slabTop: Color { live(light: 0xFFFFFF, dark: 0x2D2D34) }
    static var slabFoot: Color { live(light: 0xFCFBFE, dark: 0x25252B) }
    static var slabSide: Color { live(light: 0xD3CFDF, dark: 0x17171B) }
    static var slabShadow: Color { live(light: Color(0x281E50).opacity(0.1), dark: .black.opacity(0.6)) }
    static var slabShine: Color { live(light: Color(0x281E50).opacity(0.05), dark: .white.opacity(0.2)) }
    static var slabEdge: Color { live(light: Color(0x281E50).opacity(0.08), dark: .white.opacity(0.05)) }
    static var canvas: Color { live(light: Color(0xFCFAFA), dark: darkCanvas) }
    static var ground: Color { live(light: Color(0xECEAF1), dark: darkCanvas) }
    static var scrim: Color { live(light: .black.opacity(0.14), dark: .black.opacity(0.5)) }
    static var gridLine: Color { live(light: 0xEEEEEE, dark: 0x222227) }
    static var hairline: Color { live(light: Color(0xEEEEEE), dark: .white.opacity(0.085)) }
    static var muted: Color { live(light: 0x68686D, dark: 0xACACB0) }
    static var soft: Color { live(light: 0x8E8E93, dark: 0x8E8E93) }
    static var chipFill: Color { live(light: 0xF1F1F5, dark: 0x34343C) }
    static var chipInk: Color { live(light: 0x3A3A3C, dark: 0xD6D6DA) }
    static var moreFill: Color { soft.opacity(0.16) }
    static var rowOff: Color { live(light: 0xC2C2C8, dark: 0x606066) }
    static var grabber: Color { live(light: 0xDCDCE0, dark: 0x545456) }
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
    private static func seconds(_ builtIn: Double, _ name: String = #function) -> Double {
        liveDesign.number(name, builtIn, in: 0.05...1.5)
    }

    static var press: Animation { spring(duration: seconds(0.12)) }
    static var fade: Animation { easeOut(duration: seconds(0.18)) }
    static var follow: Animation { timingCurve(0.32, 0.72, 0, 1, duration: seconds(0.16)) }
    static var change: Animation { smooth(duration: seconds(0.18)) }
    static var settle: Animation { smooth(duration: seconds(0.22)) }
    static var keyboard: Animation { spring(duration: seconds(0.344)) }
    static func release(_ speed: CGFloat, over distance: CGFloat) -> Animation {
        interpolatingSpring(duration: seconds(0.22, "release"), bounce: 0, initialVelocity: abs(distance) < 1 ? 0 : min(max(speed / distance, -6), 12))
    }
    static var pop: Animation { spring(duration: seconds(0.28), bounce: 0.3) }
}
