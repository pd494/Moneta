import SwiftUI

struct TabFace: View {
    private static let line: CGFloat = 1.9
    private static let size: CGFloat = 23

    let tab: Panes.Tab
    let awake: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in draw(in: &context, size, awake: false) }.opacity(awake ? 0 : 1)
            Canvas { context, size in draw(in: &context, size, awake: true) }.opacity(awake ? 1 : 0)
        }
        .frame(width: 27, height: 30)
        .animation(.easeOut(duration: 0.15), value: awake)
        .accessibilityHidden(true)
        .hotReload()
    }

    private func draw(in context: inout GraphicsContext, _ size: CGSize, awake: Bool) {
        context.translateBy(x: size.width / 2, y: size.height / 2)
        let half = Self.size / 2
        let ink = GraphicsContext.Shading.color(awake ? .violet : .cardInk)
        let stroke = StrokeStyle(lineWidth: Self.line, lineCap: .round, lineJoin: .round)
        let head = switch tab {
        case .calendar: Path(roundedRect: CGRect(x: -half, y: -half + 1.5, width: Self.size, height: Self.size - 1.5), cornerRadius: 6.5, style: .continuous)
        case .todos: Path(roundedRect: CGRect(x: -half, y: -half, width: Self.size, height: Self.size), cornerRadius: 7.5, style: .continuous)
        }
        if awake { context.fill(head, with: ink) }
        context.stroke(head, with: ink, style: stroke)
        if tab == .calendar {
            for side in [-1.0, 1] {
                context.stroke(line([CGPoint(x: side * 4.8, y: -half - 1), CGPoint(x: side * 4.8, y: -half + 3)]), with: ink,
                               style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
        }
        let eyes: CGFloat = tab == .calendar ? 0.5 : -1.5
        for side in [-4.0, 4] {
            if awake {
                context.fill(Path(roundedRect: CGRect(x: side - 1.45, y: eyes - 2.1, width: 2.9, height: 4.2), cornerRadius: 1.45), with: .color(.white))
            } else {
                context.stroke(line([CGPoint(x: side - 1.7, y: eyes), CGPoint(x: side + 1.7, y: eyes)]), with: ink, style: stroke)
            }
        }
        if awake { context.stroke(mouth, with: .color(.white), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)) }
    }

    private var mouth: Path {
        switch tab {
        case .calendar:
            Path { $0.addArc(center: CGPoint(x: 0, y: 4.2), radius: 2.5, startAngle: .degrees(15), endAngle: .degrees(165), clockwise: false) }
        case .todos:
            line([CGPoint(x: -2.8, y: 4.4), CGPoint(x: -0.8, y: 6.4), CGPoint(x: 3.4, y: 2.6)])
        }
    }

    private func line(_ points: [CGPoint]) -> Path {
        Path { $0.addLines(points) }
    }
}
