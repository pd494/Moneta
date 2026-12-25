import SwiftUI

struct TabBar: View {
    nonisolated static let height: CGFloat = 56
    nonisolated static let clearance: CGFloat = 104
    private static let tab: CGFloat = 122
    private static let flick: CGFloat = 0.14

    let panes: Panes
    let travel: CGFloat
    @State private var drag: (page: CGFloat, split: CGFloat, sideways: Bool)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    button(.calendar, "Calendar")
                    button(.todos, "To-dos")
                }
                .frame(height: Self.height)
                .background(alignment: .leading) { selection }
                .glassEffect(.regular.interactive(), in: .capsule)
                add
            }
        }
        .highPriorityGesture(pull)
        .sensoryFeedback(.selection, trigger: panes.tab)
        .sensoryFeedback(.impact(weight: .light), trigger: panes.isSplit)
        .hotReload()
    }

    private func button(_ tab: Panes.Tab, _ title: String) -> some View {
        let shown = panes.shows(tab)
        return Button { panes.go(to: tab) } label: {
            HStack(spacing: 7) {
                TabFace(tab: tab, awake: shown)
                Text(title)
                    .font(.allo(14.5, weight: 600))
                    .foregroundStyle(shown ? Color.violet : .cardInk)
                    .animation(.easeOut(duration: 0.15), value: shown)
            }
            .frame(width: Self.tab, height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown ? .isSelected : [])
        .accessibilityHint("Drag up to see the calendar and to-dos together")
    }

    private var selection: some View {
        let split = min(max(panes.split, 0), 1)
        return Capsule()
            .fill(Color.cardInk.opacity(0.07))
            .frame(width: Self.tab * (1 + split) - 8)
            .padding(4)
            .offset(x: panes.page * Self.tab * (1 - split))
    }

    private var add: some View {
        Button {
            if panes.adding {
                panes.adding = false
            } else {
                panes.go(to: .todos)
                panes.adding = true
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .rotationEffect(.degrees(panes.adding ? 45 : 0))
                .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.3), value: panes.adding)
                .frame(width: Self.height, height: Self.height)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(panes.adding ? "Cancel new to-do" : "New to-do")
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let sideways = panes.split <= 0 && abs(value.translation.width) > abs(value.translation.height)
                let start = drag ?? (panes.page, panes.split, sideways)
                if drag == nil {
                    drag = start
                    panes.adding = false
                }
                var transaction = Transaction()
                transaction.tracksVelocity = true
                withTransaction(transaction) {
                    if start.sideways {
                        panes.page = min(max(start.page + value.translation.width / Self.tab, 0), 1)
                    } else {
                        let split = start.split - value.translation.height / travel
                        panes.split = split > 1 ? 1 + (split - 1) * 0.25 : max(split, 0)
                    }
                }
            }
            .onEnded { value in
                guard let start = drag else { return }
                drag = nil
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : Panes.settle) {
                    if start.sideways {
                        panes.page = panes.page + value.velocity.width / Self.tab * Self.flick > 0.5 ? 1 : 0
                    } else {
                        panes.isSplit = panes.split - value.velocity.height / travel * Self.flick > 0.5
                        panes.split = panes.isSplit ? 1 : 0
                    }
                }
            }
    }
}
