import SwiftUI

struct DragGuides: View {
    enum Side { case right, left, inside }

    static let follow = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.14)
    private static let rail = CGSize(width: 58, height: 20)
    private static let tagHeight: CGFloat = 22

    let tone: Tone
    let start: Date
    let end: Date
    let top: CGFloat
    let bottom: CGFloat
    let column: ClosedRange<CGFloat>
    let guideStart: CGFloat
    let width: CGFloat
    let height: CGFloat
    let flipped: Bool
    let side: Side
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = tone.faint
        let edge = flipped ? top : bottom
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(color.opacity(0.08))
                .frame(width: column.upperBound - column.lowerBound, height: height)
                .offset(x: column.lowerBound)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: 0.25), value: shown)
                .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.2), value: column)
            Path { path in
                path.move(to: CGPoint(x: guideStart, y: 0))
                path.addLine(to: CGPoint(x: width, y: 0))
            }
            .stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4.5, 4.5]))
            .frame(height: 1.5)
            .offset(y: edge)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: shown)
            .animation(Self.follow, value: edge)
            rail(Self.short(start), y: top)
            rail(Self.short(end), y: bottom)
            tag(y: bottom)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .hotReload()
    }

    static func short(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour!, minute = parts.minute!
        return "\((hour + 11) % 12 + 1)\(minute == 0 ? "" : String(format: ":%02d", minute))\(hour < 12 ? "a" : "p")"
    }

    static func length(_ start: Date, _ end: Date) -> String {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m")
    }

    private func rail(_ label: String, y: CGFloat) -> some View {
        let still = reduceMotion
        return Text(label)
            .font(.allo(11, weight: 700, digits: true))
            .foregroundStyle(.white)
            .frame(width: Self.rail.width, height: Self.rail.height)
            .background(tone.faint, in: .capsule)
            .keyframeAnimator(initialValue: 1.0, trigger: label) { content, scale in
                content.scaleEffect(still ? 1 : scale)
            } keyframes: { _ in
                LinearKeyframe(1.12, duration: 0.072, timingCurve: .easeOut)
                LinearKeyframe(1, duration: 0.108, timingCurve: .easeOut)
            }
            .scaleEffect(shown || reduceMotion ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
            .animation(shown ? .timingCurve(0.34, 1.56, 0.64, 1, duration: 0.3) : .easeOut(duration: 0.2), value: shown)
            .offset(x: 4, y: y - Self.rail.height / 2)
            .animation(Self.follow, value: y)
    }

    private func tag(y: CGFloat) -> some View {
        let label = Text(Self.length(start, end))
            .font(.allo(11.5, weight: 700, digits: true))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: Self.tagHeight)
            .background(Color.cardInk, in: .capsule)
            .fixedSize()
            .offset(x: shown || reduceMotion ? 0 : -6)
            .scaleEffect(shown || reduceMotion ? 1 : 0.8)
            .opacity(shown ? 1 : 0)
            .animation(shown ? .timingCurve(0.34, 1.56, 0.64, 1, duration: 0.3) : .easeOut(duration: 0.2), value: shown)
        return Group {
            switch side {
            case .right: label.offset(x: column.upperBound + 4)
            case .left: label.frame(width: max(0, column.lowerBound - 4), alignment: .trailing)
            case .inside: label.frame(width: max(0, column.upperBound - 8), alignment: .trailing)
            }
        }
        .offset(y: y - Self.tagHeight / 2)
        .animation(Self.follow, value: y)
    }
}
