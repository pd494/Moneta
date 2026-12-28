import SwiftUI

struct LongPress: UIGestureRecognizerRepresentable {
    static let press = 0.26

    var enabled = true
    var inWindow = false
    let changed: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = Self.press
        return hold
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        changed(recognizer.state, inWindow ? recognizer.location(in: nil) : context.converter.localLocation)
    }
}
