import Moneta
import SwiftUI

struct CarriedTodo: View {
    static let size = CGSize(width: 260, height: 46)
    private static let above: CGFloat = 44
    private static let morph = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.2)
    private static let settle = Duration.milliseconds(300)
    private static let patience = Duration.seconds(1)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { space in
            if let moving {
                TodoMorph(travel: moving.travel, tint: moving.tint, moving: moving, space: space.size)
                    .animation(reduceMotion ? nil : Self.morph, value: [moving.travel, moving.tint])
                    .id(moving.id)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.impact(weight: .medium), trigger: todoStore.dropped?.id) { _, id in id != nil }
        .task(id: todoStore.dropped?.landed) { await finish() }
        .hotReload()
    }

    static func chip(at finger: CGPoint, in width: CGFloat) -> CGRect {
        let x = min(max(finger.x, size.width / 2 + 12), width - size.width / 2 - 12)
        return CGRect(x: x - size.width / 2, y: finger.y - above - size.height / 2, width: size.width, height: size.height)
    }

    private var moving: Moving? {
        if let carried = todoStore.carried, let finger = todoStore.finger { return Moving(carried, at: finger) }
        return todoStore.dropped.map { Moving($0) }
    }

    private func finish() async {
        guard let dropped = todoStore.dropped else { return }
        try? await Task.sleep(for: dropped.landed ? Self.settle : Self.patience)
        guard !Task.isCancelled, todoStore.dropped?.id == dropped.id else { return }
        if case .slot(let event) = dropped.place, eventStore.lifted == event { eventStore.lifted = nil }
        withAnimation(dropped.covers ? nil : .easeOut(duration: 0.15)) { todoStore.dropped = nil }
    }
}

@MainActor private struct Moving {
    let id: UUID
    let finger: CGPoint
    let event: CalendarEvent
    let detail: String
    let target: CGRect
    let clip: CGRect?
    let monthly: Bool
    let compact: Bool
    let carrying: Bool
    let travel: CGFloat
    let tint: CGFloat
    let scale: CGFloat

    init(_ carried: TodoStore.Carried, at finger: CGPoint) {
        let start = carried.start ?? .now
        id = carried.id
        self.finger = finger
        event = CalendarEvent(id: carried.todo.id, title: carried.todo.title, start: start, end: eventStore.sketch?.end ?? start, tone: eventStore.homeTone)
        detail = carried.start?.formatted(.dateTime.hour().minute()) ?? ""
        target = carried.slot
        clip = carried.clip
        monthly = carried.monthly
        compact = true
        carrying = true
        travel = carried.start == nil ? 0 : 1
        tint = travel
        scale = carried.start != nil ? TimeGrid.lift : carried.category != nil ? 0.92 : 1
    }

    init(_ dropped: TodoStore.Dropped) {
        id = dropped.id
        finger = dropped.finger
        monthly = dropped.monthly
        compact = dropped.compact
        carrying = false
        travel = 1
        if case .slot(let event) = dropped.place {
            self.event = event
            detail = event.duration
            target = dropped.frame
            clip = dropped.clip
            tint = 1
            scale = 1
        } else {
            let size = CarriedTodo.size
            event = CalendarEvent(id: dropped.todo.id, title: dropped.todo.title, start: .now, end: .now, tone: eventStore.homeTone)
            detail = ""
            target = CGRect(x: dropped.frame.midX - size.width / 2, y: dropped.frame.midY - size.height / 2, width: size.width, height: size.height)
            clip = nil
            tint = 0
            if case .category = dropped.place { scale = 0.3 } else { scale = 1 }
        }
    }

    var lands: Bool { !carrying && tint == 1 }
    var fades: Bool { !carrying && tint == 0 }
    var past: Bool { !monthly && tint == 1 && event.end < .now }
    var radius: CGFloat { monthly ? 4 : EventPill.radius(target.height) }
}

private struct TodoMorph: View, Animatable {
    private static let follow = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.14)

    var travel: CGFloat
    var tint: CGFloat
    let moving: Moving
    let space: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(travel, tint) }
        set { (travel, tint) = (newValue.first, newValue.second) }
    }

    var body: some View {
        TodoBlock(target: moving.target, travel: travel, tint: tint, moving: moving, space: space)
            .animation(travel > 0 && !reduceMotion ? Self.follow : nil, value: moving.target)
    }
}

private struct TodoBlock: View, Animatable {
    private static let corner: CGFloat = 13

    var target: CGRect
    let travel: CGFloat
    let tint: CGFloat
    let moving: Moving
    let space: CGSize
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: CGRect.AnimatableData {
        get { target.animatableData }
        set { target.animatableData = newValue }
    }

    private var scale: CGFloat {
        if reduceMotion { return 1 }
        return shown ? moving.scale : 0.92
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Self.corner + (moving.radius - Self.corner) * tint, style: .continuous)
    }

    var body: some View {
        let frame = mix(CarriedTodo.chip(at: moving.finger, in: space.width), target)
        let whole = CGRect(origin: .zero, size: space)
        block(frame.size)
            .transaction { $0.animation = nil }
            .shadow(color: .black.opacity(moving.lands ? 0 : 0.18), radius: 12, y: 6)
            .scaleEffect(scale)
            .animation(moving.lands ? .spring(duration: 0.26, bounce: 0.5) : .easeOut(duration: 0.2), value: scale)
            .position(x: frame.midX, y: frame.midY)
            .clipShape(Path(mix(whole, moving.clip ?? whole)))
            .transaction { $0.animation = nil }
            .onAppear { shown = true }
    }

    private func block(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            TodoChip(title: moving.event.label).opacity(max(0, 1 - 2 * tint))
            if tint > 0 { face.opacity(tint) }
        }
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .background(Color.white.mix(with: moving.event.tone.block, by: tint), in: shape)
        .clipShape(shape)
        .opacity(moving.past ? 1 - 0.3 * tint : 1)
        .background(Color.canvas.opacity(tint), in: shape)
        .opacity(moving.fades ? 1 - travel : 1)
        .overlay(alignment: .topLeading) { if moving.carrying, !moving.monthly, target.width < 80 { time } }
    }

    @ViewBuilder private var face: some View {
        if moving.monthly {
            MonthPillFace(event: moving.event, size: target.size, compact: moving.compact).frame(width: target.width, height: target.height)
        } else {
            EventPill(title: moving.event.label, tone: moving.event.tone, detail: moving.detail, size: target.size)
        }
    }

    private var time: some View {
        Text(moving.detail)
            .font(.allo(10.5, weight: 700, digits: true))
            .foregroundStyle(moving.event.tone.onFaint)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(moving.event.tone.faint, in: .capsule)
            .fixedSize()
            .offset(y: -19)
            .opacity(tint)
    }

    private func mix(_ from: CGRect, _ to: CGRect) -> CGRect {
        func blend(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * travel }
        return CGRect(x: blend(from.minX, to.minX), y: blend(from.minY, to.minY), width: blend(from.width, to.width), height: blend(from.height, to.height))
    }
}

private struct MonthPillFace: UIViewRepresentable {
    let event: CalendarEvent
    let size: CGSize
    let compact: Bool

    func makeCoordinator() -> MonthPill { MonthPill() }

    func makeUIView(context: Context) -> UIView {
        let space = UIView()
        space.addSubview(context.coordinator)
        return space
    }

    func updateUIView(_ space: UIView, context: Context) {
        let pill = context.coordinator
        pill.show(event)
        pill.place(CGRect(origin: .zero, size: size))
        pill.reveal(true, compact: compact, animated: false)
    }
}

private struct TodoChip: View {
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Checkbox(done: false) {}
            Text(title).font(.allo(15, weight: 600)).foregroundStyle(Color.cardInk)
            Spacer(minLength: 6)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(width: CarriedTodo.size.width, height: CarriedTodo.size.height)
    }
}
