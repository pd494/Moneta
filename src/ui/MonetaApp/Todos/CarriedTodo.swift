import Moneta
import SwiftUI

struct CarriedTodo: View {
    static let size = CGSize(width: 260, height: 46)
    private static let above: CGFloat = 44
    private static let tilt = -4.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            if let carried = todoStore.carried, let finger = todoStore.finger {
                let held = carried.start == nil && carried.category == nil
                TodoChip(title: carried.todo.title, start: carried.start)
                    .scaleEffect(held || reduceMotion ? 1 : 0.92)
                    .rotationEffect(.degrees(held && !reduceMotion ? Self.tilt : 0))
                    .animation(.spring(duration: 0.3, bounce: 0.5), value: held)
                    .position(Self.center(finger, in: space.size.width))
                    .transition(.asymmetric(insertion: .scale(scale: 0.8).combined(with: .opacity), removal: .identity))
            }
            if let dropped = todoStore.dropped {
                DroppedTodo(dropped: dropped, from: Self.center(dropped.finger, in: space.size.width)).id(dropped.id)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.impact(weight: .medium), trigger: todoStore.dropped?.id) { _, id in id != nil }
        .hotReload()
    }

    private static func center(_ finger: CGPoint, in width: CGFloat) -> CGPoint {
        CGPoint(x: min(max(finger.x, size.width / 2 + 12), width - size.width / 2 - 12), y: finger.y - above)
    }
}

private struct DroppedTodo: View {
    let dropped: TodoStore.Dropped
    let from: CGPoint
    @State private var arrived = false
    @State private var stuck = false

    var body: some View {
        ZStack {
            TodoChip(title: dropped.todo.title, start: nil)
                .scaleEffect(arrived && isCategory ? 0.3 : 1)
                .opacity(arrived ? 0 : 1)
            if case .slot(let event) = dropped.place {
                EventPill(title: event.label, tone: event.tone, detail: event.duration, size: dropped.frame.size)
                    .shadow(color: .black.opacity(stuck ? 0 : 0.2), radius: 12, y: 6)
                    .scaleEffect(stuck ? 1 : 1.14)
                    .opacity(arrived ? 1 : 0)
            }
        }
        .position(arrived ? CGPoint(x: dropped.frame.midX, y: dropped.frame.midY) : from)
        .onAppear {
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)) { arrived = true }
            withAnimation(.spring(duration: 0.4, bounce: 0.6).delay(0.08), completionCriteria: .removed) { stuck = true } completion: {
                if todoStore.dropped?.id == dropped.id { todoStore.dropped = nil }
            }
        }
    }

    private var isCategory: Bool {
        if case .category = dropped.place { true } else { false }
    }
}

private struct TodoChip: View {
    let title: String
    let start: Date?

    var body: some View {
        HStack(spacing: 10) {
            Checkbox(done: false) {}
            Text(title).font(.allo(15, weight: 600)).foregroundStyle(Color.cardInk)
            Spacer(minLength: 6)
            if let start {
                Text(start.formatted(.dateTime.hour().minute()))
                    .font(.allo(13, weight: 600))
                    .foregroundStyle(Color.violet)
                    .contentTransition(.numericText())
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(width: CarriedTodo.size.width, height: CarriedTodo.size.height)
        .background(.white, in: .rect(cornerRadius: 13, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
    }
}
