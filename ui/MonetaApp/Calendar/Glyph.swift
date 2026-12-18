import SwiftUI

struct Glyph: View {
    enum Kind {
        case repeats, guests, pin, video, bell, note, more, arrow, back, check
    }

    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }

    var body: some View {
        let (box, size, line) = kind.metrics
        let outline = Outline(kind: kind, box: box)
        Group {
            if kind == .more {
                outline.fill()
            } else {
                outline.stroke(style: StrokeStyle(lineWidth: line * size.width / box.width, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

private extension Glyph.Kind {
    var metrics: (box: CGSize, size: CGSize, line: CGFloat) {
        switch self {
        case .repeats: (CGSize(width: 24, height: 24), CGSize(width: 15, height: 15), 2.8)
        case .guests: (CGSize(width: 24, height: 24), CGSize(width: 17, height: 17), 2.6)
        case .pin: (CGSize(width: 20, height: 24), CGSize(width: 15, height: 17), 2.8)
        case .video: (CGSize(width: 26, height: 24), CGSize(width: 18, height: 16), 2.8)
        case .bell: (CGSize(width: 22, height: 24), CGSize(width: 16, height: 17), 2.7)
        case .note: (CGSize(width: 16, height: 14), CGSize(width: 15, height: 13), 2.5)
        case .more: (CGSize(width: 14, height: 4), CGSize(width: 16, height: 4), 0)
        case .arrow: (CGSize(width: 24, height: 24), CGSize(width: 15, height: 15), 2.6)
        case .back: (CGSize(width: 11, height: 18), CGSize(width: 11, height: 18), 2.4)
        case .check: (CGSize(width: 24, height: 24), CGSize(width: 17, height: 17), 3)
        }
    }
}

private struct Outline: Shape {
    let kind: Glyph.Kind
    let box: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .repeats:
            path.addLines([CGPoint(x: 17, y: 2), CGPoint(x: 20, y: 5), CGPoint(x: 17, y: 8)])
            path.move(to: CGPoint(x: 4, y: 11))
            path.addArc(tangent1End: CGPoint(x: 4, y: 5), tangent2End: CGPoint(x: 8, y: 5), radius: 4)
            path.addLine(to: CGPoint(x: 20, y: 5))
            path.addLines([CGPoint(x: 7, y: 22), CGPoint(x: 4, y: 19), CGPoint(x: 7, y: 16)])
            path.move(to: CGPoint(x: 20, y: 13))
            path.addArc(tangent1End: CGPoint(x: 20, y: 19), tangent2End: CGPoint(x: 16, y: 19), radius: 4)
            path.addLine(to: CGPoint(x: 4, y: 19))
        case .guests:
            path.addEllipse(in: CGRect(x: 5.5, y: 4.5, width: 7, height: 7))
            arc(&path, center: CGPoint(x: 9, y: 20), radius: 6.5, from: 180, to: 360)
            arc(&path, center: CGPoint(x: 16, y: 8), radius: 3.5, from: -90, to: 90)
            arc(&path, center: CGPoint(x: 15.52, y: 19.47), radius: 6, from: -65.6, to: 5)
        case .pin:
            path.move(to: CGPoint(x: 10, y: 22))
            path.addCurve(to: CGPoint(x: 2, y: 9), control1: CGPoint(x: 10, y: 22), control2: CGPoint(x: 2, y: 15))
            arc(&path, center: CGPoint(x: 10, y: 9), radius: 8, from: 180, to: 360, joined: true)
            path.addCurve(to: CGPoint(x: 10, y: 22), control1: CGPoint(x: 18, y: 15), control2: CGPoint(x: 10, y: 22))
            path.closeSubpath()
            path.addEllipse(in: CGRect(x: 7.2, y: 6.2, width: 5.6, height: 5.6))
        case .video:
            path.addRoundedRect(in: CGRect(x: 2, y: 5, width: 16, height: 14), cornerSize: CGSize(width: 4, height: 4))
            path.addLines([CGPoint(x: 18, y: 10), CGPoint(x: 24, y: 6.5), CGPoint(x: 24, y: 17.5), CGPoint(x: 18, y: 14)])
        case .bell:
            path.move(to: CGPoint(x: 4, y: 17))
            path.addLine(to: CGPoint(x: 4, y: 10))
            arc(&path, center: CGPoint(x: 11, y: 10), radius: 7, from: 180, to: 360, joined: true)
            for point in [CGPoint(x: 18, y: 17), CGPoint(x: 20, y: 19), CGPoint(x: 2, y: 19)] { path.addLine(to: point) }
            path.closeSubpath()
            arc(&path, center: CGPoint(x: 11, y: 21), radius: 2.5, from: 180, to: 0, clockwise: false)
        case .note:
            for y in [1.0, 5, 9] { path.addLines([CGPoint(x: 1, y: y), CGPoint(x: 15, y: y)]) }
            path.addLines([CGPoint(x: 1, y: 13), CGPoint(x: 10, y: 13)])
        case .more:
            for x in [2.0, 7, 12] { path.addEllipse(in: CGRect(x: x - 1.7, y: 0.3, width: 3.4, height: 3.4)) }
        case .arrow:
            path.addLines([CGPoint(x: 5, y: 12), CGPoint(x: 19, y: 12)])
            path.addLines([CGPoint(x: 13, y: 6), CGPoint(x: 19, y: 12), CGPoint(x: 13, y: 18)])
        case .back:
            path.addLines([CGPoint(x: 9, y: 2), CGPoint(x: 2, y: 9), CGPoint(x: 9, y: 16)])
        case .check:
            path.addLines([CGPoint(x: 5, y: 12.5), CGPoint(x: 9.5, y: 17), CGPoint(x: 19, y: 7)])
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / box.width, y: rect.height / box.height)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }

    private func arc(_ path: inout Path, center: CGPoint, radius: CGFloat, from: Double, to: Double, clockwise: Bool = true, joined: Bool = false) {
        let steps = 32
        for step in 0...steps {
            let degrees = from + (clockwise ? 1 : -1) * abs(to - from) * Double(step) / Double(steps)
            let point = CGPoint(x: center.x + radius * cos(degrees * .pi / 180), y: center.y + radius * sin(degrees * .pi / 180))
            if step == 0 && !joined { path.move(to: point) } else { path.addLine(to: point) }
        }
    }
}
