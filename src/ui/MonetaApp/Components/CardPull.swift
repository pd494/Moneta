import SwiftUI

@MainActor @Observable final class CardPull {
    var offset = CGSize.zero
    @ObservationIgnored private var start: CGSize?
    @ObservationIgnored private(set) var sideways = false
    @ObservationIgnored private(set) var speed: CGFloat = 0

    func move(_ translation: CGSize, slides: Bool) {
        if start == nil { sideways = slides && abs(translation.width) > abs(translation.height) }
        let from = start ?? translation
        start = from
        if sideways {
            let across = translation.width - from.width
            offset.width = across > 0 ? across * 0.2 : across
        } else {
            offset.height = max(0, translation.height - from.height)
        }
    }

    func end(_ value: DragGesture.Value) -> Bool {
        let move = value.translation, thrown = value.predictedEndTranslation
        let speed = sideways ? -value.velocity.width : value.velocity.height
        let leaves = speed < -100 ? false : sideways ? move.width < -100 || thrown.width < -260 : move.height > 90 || thrown.height > 240
        guard leaves else {
            settle(speed: sideways ? -speed : speed)
            return false
        }
        start = nil
        self.speed = max(0, speed)
        return true
    }

    func reset() { (offset, speed) = (.zero, 0) }

    func cancel() { if start != nil { settle(speed: 0) } }

    private func settle(speed: CGFloat) {
        start = nil
        let distance = sideways ? offset.width : offset.height
        withAnimation(.release(speed, over: -distance)) { offset = .zero }
    }
}

struct PullsCard: ViewModifier {
    let pull: CardPull
    var slides = false
    let leave: () -> Void
    @GestureState private var held = false

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .updating($held) { _, held, _ in held = true }
                    .onChanged { pull.move($0.translation, slides: slides) }
                    .onEnded { if pull.end($0) { leave() } }
            )
            .onChange(of: held) { _, held in if !held { Task { pull.cancel() } } }
    }
}

struct PulledCard: ViewModifier {
    let pull: CardPull
    let shown: Bool
    let away: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(x: pull.offset.width, y: pull.offset.height + (shown || reduceMotion || pull.offset.width < 0 ? 0 : away))
            .opacity(shown || !reduceMotion ? 1 : 0)
    }
}
