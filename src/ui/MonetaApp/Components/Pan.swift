import SwiftUI

struct Pan: UIGestureRecognizerRepresentable {
    let axis: Axis
    var begins: (CGPoint) -> Bool = { _ in true }
    var located: (CGPoint) -> Void = { _ in }
    let changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> PanDelegate { PanDelegate(axis: axis, begins: begins) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.begins = begins
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        located(context.converter.localLocation)
        let moved = recognizer.translation(in: nil), speed = recognizer.velocity(in: nil)
        if axis == .horizontal { changed(recognizer.state, moved.x, speed.x) } else { changed(recognizer.state, moved.y, speed.y) }
    }
}

final class PanDelegate: NSObject, UIGestureRecognizerDelegate {
    private let axis: Axis
    var begins: (CGPoint) -> Bool

    init(axis: Axis, begins: @escaping (CGPoint) -> Bool) {
        self.axis = axis
        self.begins = begins
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: nil)
        return begins(pan.location(in: nil)) && (axis == .horizontal ? Self.isSideways(speed) : abs(speed.y) > abs(speed.x))
    }

    static func isSideways(_ speed: CGPoint) -> Bool { abs(speed.x) > 1.5 * abs(speed.y) }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { axis == .vertical }
}
