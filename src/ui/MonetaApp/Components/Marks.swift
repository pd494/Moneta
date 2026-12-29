import SwiftUI

struct Mark: Shape {
    let data: String
    let box: CGFloat

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / box
        var tokens = data.split(separator: " ").makeIterator()
        func point() -> CGPoint {
            let x = CGFloat(Double(tokens.next()!)!), y = CGFloat(Double(tokens.next()!)!)
            return CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        var path = Path()
        while let command = tokens.next() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let first = point(), second = point(), end = point()
                path.addCurve(to: end, control1: first, control2: second)
            default: path.closeSubpath()
            }
        }
        return path
    }
}

extension Mark {
}
