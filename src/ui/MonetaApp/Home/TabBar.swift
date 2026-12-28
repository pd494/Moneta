import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 62
    nonisolated static let clearance: CGFloat = 110
    nonisolated static let grabber: CGFloat = 16
    private static let tabs: CGFloat = 188
    private static let choices: CGFloat = 260
    private static let gap: CGFloat = 8
    private static let flick: CGFloat = 0.14
    private static let notches: CGFloat = 12

    let panes: Panes
    let travel: CGFloat
    let newEvent: () -> Void
    @State private var choosing = false
    @State private var start: CGFloat?
    @State private var notch = 0
    @State private var closing = false
    @State private var day = Calendar.current.component(.day, from: .now)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resting: CGFloat { max(0, 1 - 2 * panes.opened) }
    private var splitting: CGFloat { max(0, 2 * panes.opened - 1) }

    var body: some View {
        ZStack {
            seam.opacity(splitting).allowsHitTesting(panes.isSplit)
            handle.offset(y: -(Self.height / 2 + 8.5) * (1 - panes.opened) + (Divider.current == .sheet ? 10 * panes.opened : 0))
            Group {
                GlassTabs(panes: panes, day: day, enabled: start == nil && !choosing)
                    .frame(width: Self.tabs)
                    .opacity(choosing ? 0 : 1)
                    .accessibilityHidden(choosing)
                GlassEffectContainer(spacing: Self.gap / 2) {
                    ZStack {
                        if choosing {
                            choice.frame(width: Self.choices, height: Self.height)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .offset(x: (Self.tabs - Self.choices) / 2)
                        }
                        add.offset(x: (Self.tabs + Self.height) / 2 + Self.gap)
                    }
                }
            }
            .opacity(resting)
            .allowsHitTesting(!panes.isSplit)
            .accessibilityHidden(panes.isSplit)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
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

    private var seam: some View {
        Color.clear
            .frame(height: 44)
            .contentShape(.rect)
            .overlay(alignment: .leading) { if Divider.current == .next { next } }
            .overlay(alignment: .trailing) {
                if Divider.current != .sheet { plus }
            }
            .accessibilityHidden(!panes.isSplit)
    }

    private var plus: some View {
        Button(action: newEvent) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(.white.opacity(0.22), in: .circle)
                .frame(width: 56, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("New event")
    }

    private var next: some View {
        TimelineView(.everyMinute) { now in
            let event = eventStore.events(on: now.date).first { !$0.inAllDayRow && !$0.declined && $0.end > now.date }
            HStack(spacing: 5) {
                if let event {
                    Text(event.start > now.date ? event.start.formatted(.dateTime.hour().minute()) : "Now").foregroundStyle(.white.opacity(0.7)).fixedSize()
                    Text(event.label).foregroundStyle(.white)
                } else {
                    Text("Nothing left today").foregroundStyle(.white.opacity(0.7))
                }
            }
            .font(.allo(12, weight: 600))
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
        .frame(width: 130, alignment: .leading)
        .padding(.leading, TodoList.side)
    }

    private var handle: some View {
        Capsule()
            .fill(Color.cardInk.opacity(0.25).mix(with: .white, by: Divider.current == .sheet ? 0 : panes.opened))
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
                Image(uiImage: TabIcon.image(tab, on: true, day: day, dark: scheme == .dark))
                    .resizable()
                    .frame(width: 24, height: 25.7)
                    .accessibilityHidden(true)
                Text(title).font(.allo(15, weight: 600)).fixedSize()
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
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(choosing ? 45 : 0))
                .frame(width: Self.height, height: Self.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(choosing ? "Cancel" : "New")
    }

    private var highest: CGFloat { PaneLayout.highest(travel) }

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
            withTransaction(\.tracksVelocity, true) { panes.split = split > highest ? highest + (split - highest) * 0.25 : max(split, 0) }
            notch = Int(panes.split * Self.notches)
            closing = panes.split < Panes.lowest
        default:
            guard start != nil else { return }
            start = nil
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Panes.settle) {
                panes.release(toward: panes.split - speed / travel * Self.flick, highest: highest)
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
