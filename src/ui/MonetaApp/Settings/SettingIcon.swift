import SwiftUI

enum SettingIcon: Hashable {
    case accounts, connections, health, appearance, calendars, events, alerts, island, time, leave

    static let size: CGFloat = 32

    var color: Color {
        switch self {
        case .accounts: Color(0x6F63D9)
        case .connections: Color(0xD9468A)
        case .health: Color(0x3E9C8F)
        case .appearance: Color(0xE8862A)
        case .calendars: Color(0xE0453A)
        case .events: Color(0x2F80E4)
        case .alerts: Color(0xDFA312)
        case .island: Color(0x1C9FB4)
        case .time: Color(0x25A06B)
        case .leave: Color.soft
        }
    }
}

struct SettingIconView: View {
    private static let grid: CGFloat = 30

    let icon: SettingIcon

    var body: some View {
        ZStack { drawing }
            .foregroundStyle(.white, .white.opacity(0.55))
            .frame(width: Self.grid, height: Self.grid)
            .background { Self.block(0, 0, Self.grid, Self.grid, corner: 9.5).fill(icon.color.gradient).shadow(color: icon.color.opacity(0.35), radius: 3, y: 2) }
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
            Self.heart
        case .appearance:
            Path(ellipseIn: CGRect(x: 7, y: 7, width: 16, height: 16)).fill(.secondary)
            Path { $0.addArc(center: CGPoint(x: 15, y: 15), radius: 8, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false) }
        case .calendars:
            Self.block(6.4, 6.4, 17.2, 17.2, corner: 5)
            Text(Date.now, format: .dateTime.day()).font(.allo(11.5, weight: 800)).foregroundStyle(icon.color).position(x: 15, y: 15.2)
        case .events:
            Self.block(7, 8, 16, 8, corner: 3)
            Self.block(7, 18.2, 10, 4.2, corner: 2.1).fill(.secondary)
        case .alerts:
            Self.bell
            Self.block(12, 21, 6, 2.6, corner: 1.3).fill(.secondary)
        case .island:
            Self.block(6, 10.5, 18, 9, corner: 4.5)
            Path(ellipseIn: CGRect(x: 17.6, y: 13, width: 4, height: 4)).fill(icon.color)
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
