import SwiftUI

struct LongPress: UIGestureRecognizerRepresentable {
    static let press = 0.26
    static let slow = 0.4

    var enabled = true
    var duration = press
    var inWindow = false
    let changed: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = duration
        return hold
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        changed(recognizer.state, inWindow ? recognizer.location(in: nil) : context.converter.localLocation)
    }
}
