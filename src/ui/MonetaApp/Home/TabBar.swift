import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 62
    nonisolated static let clearance: CGFloat = 104
    nonisolated static let grabber: CGFloat = 16
    private static let rest = CGSize(width: 188, height: height)
    private static let split = CGSize(width: 92, height: 40)
    private static let choice: CGFloat = 114
    private static let gap: CGFloat = 8
    private static let flick: CGFloat = 0.14
    private static let edge: CGFloat = 90

    let panes: Panes
    let travel: CGFloat
    let newEvent: () -> Void
    @State private var choosing = false
    @State private var lifts = 0
    @State private var day = Calendar.current.component(.day, from: .now)
    @GestureState private var pulling = false
    @State private var drag: (page: CGFloat, split: CGFloat, sideways: Bool)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var size: CGSize {
        CGSize(width: Self.rest.width + (Self.split.width - Self.rest.width) * panes.opened,
               height: Self.rest.height + (Self.split.height - Self.rest.height) * panes.opened)
    }

    private var height: CGFloat { choosing ? min(size.height, 48) : size.height }

    var body: some View {
        HStack(spacing: Self.gap) {
            Color.clear.frame(width: height, height: height)
            Group {
                if choosing {
                    choices
                        .frame(width: 2 * Self.choice, height: height)
                        .glassEffect(.regular.interactive(), in: .capsule)
                } else {
                    AppleTabs.framed(panes, size: size, titled: panes.opened <= 0, day: day).id(lifts)
                }
            }
            .transition(.opacity)
            .overlay(alignment: .top) { handle }
            add
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.2), value: choosing)
        .highPriorityGesture(pull)
        .onChange(of: pulling) { _, pulling in
            if !pulling { Task { settle(velocity: .zero) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            day = Calendar.current.component(.day, from: .now)
        }
        .onChange(of: panes.adding || panes.naming) { choosing = false }
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .hotReload()
    }

    private var handle: some View {
        Capsule()
            .fill(Color.cardInk.opacity(0.25))
            .frame(width: 36, height: 5)
            .padding(.bottom, 6)
            .frame(width: 92, height: 24, alignment: .bottom)
            .contentShape(.rect)
            .offset(y: -24)
            .accessibilityElement()
            .accessibilityLabel(panes.isSplit ? "Close the split" : "Show both")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { panes.toggleSplit() }
    }

    private var choices: some View {
        HStack(spacing: 0) {
            choice("New event", .calendar, pick: newEvent)
            Color.cardInk.opacity(0.12).frame(width: 1, height: 22)
            choice("New to-do", .todos) { panes.adding = true }
        }
    }

    private func choice(_ title: String, _ tab: Panes.Tab, pick: @escaping () -> Void) -> some View {
        Button {
            choosing = false
            pick()
        } label: {
            HStack(spacing: 7) {
                TabIcon(tab: tab, day: day, selected: true, scale: (20 - 3 * panes.opened) / 27)
                Text(title).font(.allo(13, weight: 600)).fixedSize()
            }
            .foregroundStyle(Color.cardInk)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var add: some View {
        Button { choosing.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: 15 + 4 * (1 - panes.opened), weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(choosing ? 45 : 0))
                .frame(width: height, height: height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(choosing ? "Cancel" : "New")
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($pulling) { _, pulling, _ in pulling = true }
            .onChanged { value in
                if drag == nil {
                    panes.begin()
                    choosing = false
                }
                let sideways = panes.split <= 0 && abs(value.translation.width) > abs(value.translation.height)
                if drag == nil, !sideways { lifts += 1 }
                let start = drag ?? (panes.page, panes.split, sideways)
                drag = start
                withTransaction(\.tracksVelocity, true) {
                    if start.sideways {
                        panes.page = min(max(start.page + value.translation.width / Self.rest.width * 2, 0), 1)
                    } else {
                        let split = start.split - value.translation.height / travel
                        panes.split = split > 1 ? 1 + (split - 1) * 0.25 : max(split, 0)
                    }
                }
            }
            .onEnded { settle(velocity: $0.velocity) }
    }

    private func settle(velocity: CGSize) {
        guard let start = drag else { return }
        drag = nil
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Panes.settle) {
            if start.sideways {
                panes.page = panes.page + velocity.width / Self.rest.width * 2 * Self.flick > 0.5 ? 1 : 0
            } else {
                panes.release(toward: panes.split - velocity.height / travel * Self.flick, edge: Self.edge / travel)
            }
        }
    }
}
