import SwiftUI

enum SettingIcon {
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
        ZStack {
            sheet.fill(Color(light: icon.color.opacity(0.22), dark: icon.color.opacity(0.36)))
            drawing.clipShape(icon == .connections || icon == .leave ? Path(CGRect(x: 0, y: 0, width: Self.grid, height: Self.grid)) : sheet)
        }
        .foregroundStyle(icon.color)
        .frame(width: Self.grid, height: Self.grid)
        .scaleEffect(SettingIcon.size / Self.grid)
        .frame(width: SettingIcon.size, height: SettingIcon.size)
        .accessibilityHidden(true)
        .hotReload()
    }

    private var sheet: Path {
        switch icon {
        case .connections: Self.block(11, 3, 16, 16, corner: 6)
        case .leave: Self.block(3, 3, 15, 24, corner: 6.5)
        case .time: Path(ellipseIn: CGRect(x: 3, y: 3, width: 24, height: 24))
        default: Self.block(3, 3, 24, 24, corner: 7.5)
        }
    }

    @ViewBuilder private var drawing: some View {
        switch icon {
        case .accounts:
            Path(ellipseIn: CGRect(x: 10.6, y: 7.2, width: 8.8, height: 8.8))
            Path(ellipseIn: CGRect(x: 6.6, y: 18.4, width: 16.8, height: 17))
        case .connections:
            Self.block(3, 11, 16, 16, corner: 6)
            stroke(width: 2.3) { $0.addLines([CGPoint(x: 11, y: 15.4), CGPoint(x: 11, y: 22.6)]); $0.addLines([CGPoint(x: 7.4, y: 19), CGPoint(x: 14.6, y: 19)]) }.foregroundStyle(.white)
        case .health:
            Path { path in
                path.move(to: CGPoint(x: 15, y: 22.4))
                path.addCurve(to: CGPoint(x: 7.4, y: 13.2), control1: CGPoint(x: 10.4, y: 19.4), control2: CGPoint(x: 7.4, y: 16.6))
                path.addCurve(to: CGPoint(x: 15, y: 11.4), control1: CGPoint(x: 7.4, y: 8.4), control2: CGPoint(x: 13.2, y: 7.4))
                path.addCurve(to: CGPoint(x: 22.6, y: 13.2), control1: CGPoint(x: 16.8, y: 7.4), control2: CGPoint(x: 22.6, y: 8.4))
                path.addCurve(to: CGPoint(x: 15, y: 22.4), control1: CGPoint(x: 22.6, y: 16.6), control2: CGPoint(x: 19.6, y: 19.4))
            }
        case .appearance:
            Path { $0.addArc(center: CGPoint(x: 15, y: 15), radius: 7, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false) }
            stroke(width: 2.4) { $0.addEllipse(in: CGRect(x: 8.4, y: 8.4, width: 13.2, height: 13.2)) }
        case .calendars:
            Path(CGRect(x: 3, y: 3, width: 24, height: 8.5))
            Text(Date.now, format: .dateTime.day())
                .font(.allo(11.5, weight: 800))
                .foregroundStyle(Color(light: icon.color, dark: .cardInk))
                .position(x: 15, y: 19.3)
        case .events:
            Self.block(7.5, 8, 15, 8.5, corner: 3.2)
            stroke { $0.addLines([CGPoint(x: 8.8, y: 21.4), CGPoint(x: 16.2, y: 21.4)]) }
        case .alerts:
            Self.bell
            stroke(width: 2.1) { path in
                path.move(to: CGPoint(x: 12.9, y: 22.4))
                path.addQuadCurve(to: CGPoint(x: 17.1, y: 22.4), control: CGPoint(x: 15, y: 24.6))
            }
        case .island:
            Self.block(6.5, 10.5, 17, 9, corner: 4.5)
            Path(ellipseIn: CGRect(x: 17.2, y: 13, width: 4, height: 4)).foregroundStyle(.white)
        case .time:
            stroke { $0.addLines([CGPoint(x: 15, y: 8.6), CGPoint(x: 15, y: 15), CGPoint(x: 19.4, y: 17.8)]) }
        case .leave:
            stroke { path in
                path.addLines([CGPoint(x: 12, y: 15), CGPoint(x: 25.4, y: 15)])
                path.addLines([CGPoint(x: 20.6, y: 10.2), CGPoint(x: 25.4, y: 15), CGPoint(x: 20.6, y: 19.8)])
            }
        }
    }

    private func stroke(width: CGFloat = 2.6, _ draw: (inout Path) -> Void) -> some View {
        Path(draw).stroke(style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private static func block(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: corner, style: .continuous)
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
