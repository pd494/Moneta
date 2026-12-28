import SwiftUI
import UIKit

@MainActor enum TabIcon {
    private static let size = CGSize(width: 28, height: 30)

    static func image(_ tab: Panes.Tab, on: Bool, day: Int, dark: Bool) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            let context = renderer.cgContext
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: (tab == .calendar ? -7 : 7) * .pi / 180)
            let strong = on ? UIColor(Color.violet).resolvedColor(with: traits) : UIColor(white: 0.56, alpha: 1)
            let light = UIColor(on ? Color(light: 0xDCD7FB, dark: 0x37325F) : Color(light: 0xE3E3E3, dark: 0x3A3A3E)).resolvedColor(with: traits)
            switch tab {
            case .calendar: page(day, strong: strong, light: light, ink: on && !dark ? strong : UIColor(Color.cardInk).resolvedColor(with: traits))
            case .todos: cards(strong: strong, light: light)
            }
        }
        .withRenderingMode(.alwaysOriginal)
    }

    private static func page(_ day: Int, strong: UIColor, light: UIColor, ink: UIColor) {
        let page = CGRect(x: -11.5, y: -11, width: 23, height: 22.5)
        fill(page, light)
        UIGraphicsGetCurrentContext()?.saveGState()
        UIBezierPath(rect: CGRect(x: page.minX, y: page.minY, width: page.width, height: 7.6)).addClip()
        fill(page, strong)
        UIGraphicsGetCurrentContext()?.restoreGState()
        let number = NSAttributedString(string: "\(day)", attributes: [.font: UIFont.allo(11.5, weight: 800), .foregroundColor: ink])
        let size = number.size()
        number.draw(at: CGPoint(x: -size.width / 2, y: 4 - size.height / 2))
    }

    private static func cards(strong: UIColor, light: UIColor) {
        fill(CGRect(x: -8, y: -12.5, width: 20, height: 21), light)
        fill(CGRect(x: -11.5, y: -9.5, width: 21, height: 21), strong)
        let check = UIBezierPath()
        check.move(to: CGPoint(x: -6, y: 1.2))
        check.addLine(to: CGPoint(x: -2.4, y: 4.8))
        check.addLine(to: CGPoint(x: 4.4, y: -2.6))
        check.lineWidth = 2.6
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        UIColor.white.setStroke()
        check.stroke()
    }

    private static func fill(_ rect: CGRect, _ color: UIColor) {
        color.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
    }
}
