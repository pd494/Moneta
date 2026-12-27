import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 62
    nonisolated static let clearance: CGFloat = 110
    nonisolated static let grabber: CGFloat = 16
    private static let bar = (rest: CGSize(width: 188, height: height), split: CGSize(width: 92, height: 40))
    private static let choices = (rest: CGFloat(260), split: CGFloat(216))
    private static let gap: CGFloat = 8
    private static let flick: CGFloat = 0.14
    private static let edge: CGFloat = 90
    private static let notches: CGFloat = 12

    let panes: Panes
    let travel: CGFloat
    let newEvent: () -> Void
    @State private var choosing = false
    @State private var start: CGFloat?
    @State private var notch = 0
    @State private var closing = false
    @State private var day = Calendar.current.component(.day, from: .now)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var size: CGSize {
        CGSize(width: shrink(Self.bar.rest.width, Self.bar.split.width), height: shrink(Self.bar.rest.height, Self.bar.split.height))
    }

    var body: some View {
        let size = size
        let choices = shrink(Self.choices.rest, Self.choices.split)
        ZStack {
            handle.offset(y: -size.height / 2 - 8.5)
            GlassTabs(panes: panes, day: day, enabled: start == nil && !choosing)
                .frame(width: size.width, height: size.height)
                .opacity(choosing ? 0 : 1)
                .accessibilityHidden(choosing)
            GlassEffectContainer(spacing: Self.gap / 2) {
                ZStack {
                    if choosing {
                        choice.frame(width: choices, height: size.height)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .offset(x: (size.width - choices) / 2)
                    }
                    add.offset(x: (size.width + size.height) / 2 + Self.gap)
                }
            }
        }
        .frame(width: 2 * Self.choices.rest - Self.bar.rest.width, height: size.height)
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.1), value: choosing)
        .gesture(Pull(changed: pull))
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.selection, trigger: notch)
        .sensoryFeedback(.impact(weight: .medium), trigger: closing) { _, _ in start != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                day = Calendar.current.component(.day, from: .now)
            }
        }
        .hotReload()
    }

    private func shrink(_ rest: CGFloat, _ split: CGFloat) -> CGFloat { rest + (split - rest) * panes.opened }

    private var handle: some View {
        Capsule()
            .fill(Color.cardInk.opacity(0.25))
            .frame(width: 36, height: 5)
            .frame(width: 120, height: 2 * Self.grabber)
            .contentShape(.rect)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(panes.isSplit ? "Close the split" : "Show both")
            .accessibilityAction { panes.toggleSplit() }
    }

    private var choice: some View {
        HStack(spacing: 0) {
            option("New event", .calendar, pick: newEvent)
            Color.cardInk.opacity(0.12).frame(width: 1, height: 22)
            option("New to-do", .todos) { panes.adding = true }
        }
    }

    private func option(_ title: String, _ tab: Panes.Tab, pick: @escaping () -> Void) -> some View {
        Button {
            choosing = false
            pick()
        } label: {
            HStack(spacing: 6) {
                Image(uiImage: TabIcon.image(tab, on: true, day: day))
                    .resizable()
                    .frame(width: shrink(24, 20), height: shrink(25.7, 21.4))
                    .accessibilityHidden(true)
                Text(title).font(.allo(shrink(15, 13), weight: 600)).fixedSize()
            }
            .foregroundStyle(Color.cardInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var add: some View {
        Button { choosing.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: shrink(21, 16), weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(choosing ? 45 : 0))
                .frame(width: size.height, height: size.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(choosing ? "Cancel" : "New")
    }

    private func pull(_ state: UIGestureRecognizer.State, moved: CGFloat, speed: CGFloat) {
        switch state {
        case .began:
            panes.begin()
            choosing = false
            start = panes.split
            closing = panes.split < Panes.lowest
        case .changed:
            guard let start else { return }
            let split = start - moved / travel
            withTransaction(\.tracksVelocity, true) { panes.split = split > 1 ? 1 + (split - 1) * 0.25 : max(split, 0) }
            notch = Int(panes.split * Self.notches)
            closing = panes.split < Panes.lowest
        default:
            guard start != nil else { return }
            start = nil
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Panes.settle) {
                panes.release(toward: panes.split - speed / travel * Self.flick, edge: Self.edge / travel)
            }
        }
    }
}

private struct Pull: UIGestureRecognizerRepresentable {
    let changed: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Upright { Upright() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        changed(recognizer.state, recognizer.translation(in: nil).y, recognizer.velocity(in: nil).y)
    }
}

private final class Upright: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: nil)
        return abs(velocity.y) > abs(velocity.x)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
