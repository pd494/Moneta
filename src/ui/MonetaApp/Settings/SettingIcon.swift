import SwiftUI

enum SettingIcon {
    case accounts, connections, health, appearance, calendars, events, alerts, island, time, leave

    @MainActor static var size: CGFloat { 28 * textSize.scale }
    @MainActor static var inset: CGFloat { 30 + size }
}

struct SettingIconView: View {
    private static let grid: CGFloat = 30

    let icon: SettingIcon

    var body: some View {
        ZStack { drawing }
            .foregroundStyle(Color.cardInk, Color.violetInk)
            .frame(width: Self.grid, height: Self.grid)
            .scaleEffect(SettingIcon.size / Self.grid)
            .frame(width: SettingIcon.size, height: SettingIcon.size)
            .accessibilityHidden(true)
            .hotReload()
    }

    @ViewBuilder private var drawing: some View {
        switch icon {
        case .accounts:
            Path(ellipseIn: CGRect(x: 10.8, y: 6.6, width: 8.4, height: 8.4))
            Path(ellipseIn: CGRect(x: 6.8, y: 16.6, width: 16.4, height: 13)).fill(.secondary).clipShape(Path(CGRect(x: 0, y: 0, width: 30, height: 23.6)))
        case .connections:
            Self.block(12.2, 6.6, 11.2, 11.2, corner: 4).fill(.secondary)
            Self.block(6.6, 12.2, 11.2, 11.2, corner: 4)
        case .health:
            Self.heart.fill(Color.nowLine).scaleEffect(1.4)
        case .appearance:
            Path(ellipseIn: CGRect(x: 7, y: 7, width: 16, height: 16)).fill(.secondary)
            Path { $0.addArc(center: CGPoint(x: 15, y: 15), radius: 8, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false) }
        case .calendars:
            Self.block(6.4, 7.4, 17.2, 16.2, corner: 5).fill(.secondary)
            Self.block(9.8, 5.2, 2.6, 5, corner: 1.3)
            Self.block(17.6, 5.2, 2.6, 5, corner: 1.3)
            Text(Date.now, format: .dateTime.day()).font(.allo(10.5, weight: 800)).foregroundStyle(Color.raised).position(x: 15, y: 16.6)
        case .events:
            Self.block(7, 8, 16, 8, corner: 3)
            Self.block(7, 18.2, 10, 4.2, corner: 2.1).fill(.secondary)
        case .alerts:
            Self.bell
            Self.block(12, 21, 6, 2.6, corner: 1.3).fill(.secondary)
        case .island:
            Self.block(6, 9.4, 18, 11.2, corner: 5.6)
            Path(ellipseIn: CGRect(x: 9, y: 12.8, width: 4.4, height: 4.4)).fill(Color.raised)
            Self.block(15.4, 13.7, 5.6, 2.6, corner: 1.3).fill(Color.raised)
        case .time:
            Path(ellipseIn: CGRect(x: 6.6, y: 6.6, width: 16.8, height: 16.8)).fill(.secondary)
            stroke { $0.addLines([CGPoint(x: 15, y: 10.4), CGPoint(x: 15, y: 15), CGPoint(x: 18.2, y: 17)]) }
        case .leave:
            Self.block(7, 7.4, 8.4, 15.2, corner: 3.2).fill(.secondary)
            stroke { path in
                path.addLines([CGPoint(x: 13, y: 15), CGPoint(x: 22.8, y: 15)])
                path.addLines([CGPoint(x: 19.4, y: 11.6), CGPoint(x: 22.8, y: 15), CGPoint(x: 19.4, y: 18.4)])
            }
        }
    }

    private func stroke(_ draw: (inout Path) -> Void) -> some View {
        Path(draw).stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
    }

    private static func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: corner, style: .continuous)
    }

    private static let heart = Path { path in
        path.move(to: CGPoint(x: 15, y: 22.8))
        path.addCurve(to: CGPoint(x: 7, y: 13.2), control1: CGPoint(x: 10.4, y: 19.8), control2: CGPoint(x: 7, y: 16.8))
        path.addCurve(to: CGPoint(x: 15, y: 11.2), control1: CGPoint(x: 7, y: 8.2), control2: CGPoint(x: 13.2, y: 7))
        path.addCurve(to: CGPoint(x: 23, y: 13.2), control1: CGPoint(x: 16.8, y: 7), control2: CGPoint(x: 23, y: 8.2))
        path.addCurve(to: CGPoint(x: 15, y: 22.8), control1: CGPoint(x: 23, y: 16.8), control2: CGPoint(x: 19.6, y: 19.8))
    }

    private static let bell = Path { path in
        path.move(to: CGPoint(x: 15, y: 7.2))
        path.addCurve(to: CGPoint(x: 9.4, y: 13), control1: CGPoint(x: 11.5, y: 7.2), control2: CGPoint(x: 9.4, y: 9.8))
        path.addCurve(to: CGPoint(x: 7.7, y: 18.9), control1: CGPoint(x: 9.4, y: 16.6), control2: CGPoint(x: 7.7, y: 17.6))
        path.addCurve(to: CGPoint(x: 8.9, y: 20), control1: CGPoint(x: 7.7, y: 19.6), control2: CGPoint(x: 8.2, y: 20))
        path.addLine(to: CGPoint(x: 21.1, y: 20))
        path.addCurve(to: CGPoint(x: 22.3, y: 18.9), control1: CGPoint(x: 21.8, y: 20), control2: CGPoint(x: 22.3, y: 19.6))
        path.addCurve(to: CGPoint(x: 20.6, y: 13), control1: CGPoint(x: 22.3, y: 17.6), control2: CGPoint(x: 20.6, y: 16.6))
        path.addCurve(to: CGPoint(x: 15, y: 7.2), control1: CGPoint(x: 20.6, y: 9.8), control2: CGPoint(x: 18.5, y: 7.2))
    }
}
