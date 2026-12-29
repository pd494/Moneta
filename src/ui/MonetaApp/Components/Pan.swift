import SwiftUI

struct Pan: UIGestureRecognizerRepresentable {
    let axis: Axis
    var toward: FloatingPointSign?
    var begins: () -> Bool = { true }
    var starts: (CGPoint, CGFloat) -> Bool = { _, _ in true }
    var located: (CGPoint) -> Void = { _ in }
    let changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> PanDelegate { PanDelegate(axis: axis, toward: toward, begins: begins, starts: starts) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.begins = begins
        context.coordinator.starts = starts
        context.coordinator.toward = toward
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        located(context.converter.localLocation)
        let moved = recognizer.translation(in: nil), speed = recognizer.velocity(in: nil)
        if axis == .horizontal { changed(recognizer.state, moved.x, speed.x) } else { changed(recognizer.state, moved.y, speed.y) }
    }
}

final class PanDelegate: NSObject, UIGestureRecognizerDelegate {
    private let axis: Axis
    var toward: FloatingPointSign?
    var begins: () -> Bool
    var starts: (CGPoint, CGFloat) -> Bool

    init(axis: Axis, toward: FloatingPointSign? = nil, begins: @escaping () -> Bool, starts: @escaping (CGPoint, CGFloat) -> Bool = { _, _ in true }) {
        self.axis = axis
        self.toward = toward
        self.begins = begins
        self.starts = starts
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: nil), along = axis == .horizontal ? speed.x : speed.y
        if let toward, along.sign != toward { return false }
        let now = pan.location(in: nil), moved = pan.translation(in: nil)
        return begins() && starts(CGPoint(x: now.x - moved.x, y: now.y - moved.y), along) && (axis == .horizontal ? Self.isSideways(speed) : abs(speed.y) > abs(speed.x))
    }

    static func isSideways(_ speed: CGPoint) -> Bool { abs(speed.x) > 1.5 * abs(speed.y) }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { axis == .vertical }
}
