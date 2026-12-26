import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 56
    nonisolated static let clearance: CGFloat = 104
    nonisolated static let grabber: CGFloat = 16
    private static let tab: CGFloat = 122
    private static let choice: CGFloat = 134
    private static let face: CGFloat = 54
    private static let flick: CGFloat = 0.14
    private static let edge: CGFloat = 90

    let panes: Panes
    let travel: CGFloat
    let newEvent: () -> Void
    @State private var choosing = false
    @GestureState private var pulling = false
    @State private var drag: (page: CGFloat, split: CGFloat, sideways: Bool)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tab: CGFloat { Self.tab - (Self.tab - Self.face) * panes.opened }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    button(.calendar, "Calendar")
                    button(.todos, "To-dos")
                }
                .background(alignment: .leading) { selection }
                .frame(width: choosing ? 2 * Self.choice : nil, height: Self.height)
                .opacity(choosing ? 0 : 1)
                .allowsHitTesting(!choosing)
                .accessibilityHidden(choosing)
                .overlay { if choosing { choices } }
                .glassEffect(.regular.interactive(), in: .capsule)
                add
            }
        }
        .overlay(alignment: .top) {
            Capsule()
                .fill(Color.cardInk.opacity(0.25))
                .frame(width: 36, height: 5)
                .frame(width: 120, height: 2 * Self.grabber)
                .contentShape(.rect)
                .offset(y: -1.75 * Self.grabber)
                .accessibilityHidden(true)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.2), value: choosing)
        .highPriorityGesture(pull)
        .onChange(of: pulling) { _, pulling in
            if !pulling { Task { settle(velocity: .zero) } }
        }
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .hotReload()
    }

    private func button(_ tab: Panes.Tab, _ title: String) -> some View {
        let shown = panes.shows(tab)
        return Button { panes.go(to: tab) } label: {
            HStack(spacing: 0) {
                TabFace(tab: tab, awake: shown)
                Squeeze(amount: panes.opened) {
                    Text(title)
                        .font(.allo(14.5, weight: 600))
                        .foregroundStyle(shown ? Color.violet : .cardInk)
                        .animation(.easeOut(duration: 0.15), value: shown)
                        .fixedSize()
                        .padding(.leading, 7)
                }
                .opacity(1 - panes.opened)
            }
            .frame(width: self.tab, height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(shown ? .isSelected : [])
        .accessibilityAction(named: panes.isSplit ? "Close the split" : "Show both") { panes.toggleSplit() }
    }

    private var choices: some View {
        HStack(spacing: 0) {
            choice("New event", "calendar", pick: newEvent)
            Color.cardInk.opacity(0.12).frame(width: 1, height: 22)
            choice("New to-do", "checkmark.circle") { panes.adding = true }
        }
    }

    private func choice(_ title: String, _ symbol: String, pick: @escaping () -> Void) -> some View {
        Button {
            choosing = false
            pick()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(.allo(14, weight: 600)).fixedSize()
            }
            .foregroundStyle(Color.cardInk)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var selection: some View {
        let split = panes.opened
        return Capsule()
            .fill(Color.cardInk.opacity(0.07))
            .frame(width: tab * (1 + split) - 8)
            .padding(4)
            .offset(x: (panes.page + (1 - 2 * panes.page) * panes.fill) * tab * (1 - split))
    }

    private var add: some View {
        Button { choosing.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(choosing ? 45 : 0))
                .frame(width: Self.height, height: Self.height)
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
                let start = drag ?? (panes.page, panes.split, sideways)
                drag = start
                withTransaction(\.tracksVelocity, true) {
                    if start.sideways {
                        panes.page = min(max(start.page + value.translation.width / Self.tab, 0), 1)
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
                panes.page = panes.page + velocity.width / Self.tab * Self.flick > 0.5 ? 1 : 0
            } else {
                panes.release(toward: panes.split - velocity.height / travel * Self.flick, edge: Self.edge / travel)
            }
        }
    }
}

private struct Squeeze: Layout {
    var amount: CGFloat

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: size.width * (1 - amount), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: .unspecified)
    }
}
