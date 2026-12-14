import SwiftUI

struct Note: Identifiable {
    let id: String
    let source: Source?
    let detail: String?
    let duration: String
    var x: CGFloat = 0
    var row: Double = 0
    var angle: Double = 0
    var depth: CGFloat = 1

    init(_ title: String, _ source: Source? = nil, _ detail: String? = nil, _ duration: String = "30m") {
        id = title
        self.source = source
        self.detail = detail
        self.duration = duration
    }

    func at(_ x: CGFloat, _ row: Double, _ angle: Double, _ depth: CGFloat) -> Note {
        var note = self
        note.x = x
        note.row = row
        note.angle = angle
        note.depth = depth
        return note
    }
}

private let starting = [
    Note("Agenda empty state", .linear, "MON-14", "1h").at(1, DayFrame.above, 3, 0.9),
    Note("Book flights", nil, nil, "15m").at(0, DayFrame.above, -3, 0.9),
    Note("Add week view", .pullRequest, "#91", "45m").at(1, 1.5, 2, 1.0),
    Note("Gym", nil, nil, "1h").at(1, 7.5, -2, 1.0),
    Note("Pay rent", nil, nil, "15m").at(0, 2.5, -2, 1.0),
    Note("Triage inbox", .linear, "MON-9", "30m").at(0, 8.5, 2, 0.9),
    Note("Send invoice").at(0, DayFrame.below, -3, 0.8),
    Note("Fix calendar sync", .issue, "#82", "1h").at(1, DayFrame.below, 2, 1.0),
]

private let pool = [
    Note("Call mom"),
    Note("Review onboarding", .pullRequest, "#97", "45m"),
    Note("Water plants", nil, nil, "15m"),
    Note("Ship repeat rules", .linear, "MON-22", "1h"),
    Note("Dark mode flicker", .issue, "#104"),
    Note("Pick up laundry"),
    Note("Bump to Swift 6.3", .pullRequest, "#99", "45m"),
    Note("Plan offsite", .linear, "MON-31", "1h"),
    Note("Renew passport"),
    Note("Crash on sign-out", .issue, "#88", "1h"),
]

private struct Hold {
    let id: String
    let start: CGPoint
    var finger: CGPoint
    var translation = CGSize.zero
}

struct CardBoard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = Tilt()
    @State private var appeared = false
    @State private var notes = starting
    @State private var rest: [String: CGPoint] = [:]
    @State private var widths: [String: CGFloat] = [:]
    @State private var flights: [String: Glide] = [:]
    @State private var hold: Hold?
    @GestureState private var dragging = false
    @State private var stack = starting.map(\.id)
    @State private var placed: [String: Int] = [:]
    @State private var landed: Set<String> = []
    @State private var falling: Set<String> = []
    @State private var done: Set = ["Send invoice"]
    @State private var drops = 0

    var body: some View {
        GeometryReader { board in
            let layout = DayFrame(board.size)
            ZStack {
                DayCalendar(frame: layout, hover: hover(in: layout), length: notes.first { $0.id == hold?.id }?.duration ?? "1h")
                ZStack {
                    ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                        NoteCard(
                            note: note, index: index, lifted: hold?.id == note.id, appeared: appeared,
                            block: placed[note.id] != nil, landed: landed.contains(note.id),
                            falling: falling.contains(note.id), done: done.contains(note.id),
                            size: CGSize(width: layout.eventWidth, height: layout.blockHeight(note.duration))
                        ) { toggle(note.id) }
                        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
                            if placed[note.id] == nil { widths[note.id] = width }
                        }
                        .modifier(Sway(tilt: tilt, depth: placed[note.id] == nil ? note.depth : 0))
                        .position(anchor(note, in: layout))
                        .modifier(Flight(paused: flights[note.id] == nil) { offset(of: note.id, at: $0) })
                        .gesture(drag(note, in: layout))
                        .zIndex(landed.contains(note.id) ? -1 : Double(stack.firstIndex(of: note.id) ?? 0))
                    }
                }
            }
            .frame(width: board.size.width, height: board.size.height)
            .coordinateSpace(.named("board"))
            .sensoryFeedback(.selection, trigger: hover(in: layout)) { _, row in row != nil }
            .task {
                for (index, note) in notes.enumerated() {
                    fall(note, after: 1 + Double(index) * 0.2, response: 0.85, in: layout)
                }
                try? await Task.sleep(for: .milliseconds(120))
                appeared = true
            }
        }
        .sensoryFeedback(.selection, trigger: hold?.id) { _, id in id != nil }
        .onChange(of: dragging) { _, active in
            guard !active, let hold else { return }
            withAnimation(.spring(duration: 0.4)) {
                rest[hold.id] = hold.start
                self.hold = nil
            }
        }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: drops)
        .sensoryFeedback(.impact(weight: .medium), trigger: landed)
        .sensoryFeedback(.impact(weight: .light), trigger: done)
        .onAppear { if !reduceMotion { tilt.start() } }
        .onDisappear { tilt.stop() }
        .hotReload()
    }

    private func toggle(_ id: String) {
        if done.remove(id) == nil { done.insert(id) }
    }

    private func hover(in layout: DayFrame) -> Int? {
        hold.flatMap { layout.row(at: $0.finger) }.flatMap { nearestFree($0, in: layout) }
    }

    private func nearestFree(_ row: Int, in layout: DayFrame) -> Int? {
        (0..<DayFrame.rows).filter { isFree($0, in: layout) }.min { abs($0 - row) < abs($1 - row) }
    }

    private func anchor(_ note: Note, in layout: DayFrame) -> CGPoint {
        let point = layout.point(note.x, note.row)
        let half = widths[note.id, default: 0] / 2 + 12
        return CGPoint(x: min(max(point.x, half), layout.size.width - half), y: point.y)
    }

    private func spot(near note: Note, in layout: DayFrame) -> (x: CGFloat, row: Double)? {
        let taken = layout.blocked.union(placed.values)
        let now = DayFrame.nowRow(.now)
        let resting = notes.filter { placed[$0.id] == nil }
        let end = DayFrame.below
        let spots: [(x: CGFloat, row: Double)] = [(0, DayFrame.above), (1, DayFrame.above), (0, end), (1, end)]
            + (0..<DayFrame.rows).map { (1, Double($0) + 0.5) }
        return spots
            .filter { spot in
                layout.clear(spot.row, leading: spot.x < 0.5, taken: taken, now: now)
                    && !resting.contains { $0.x == spot.x && abs(layout.line($0.row) - layout.line(spot.row)) < 40 }
            }
            .min { abs($0.row - note.row) + abs($0.x - note.x) * 4 < abs($1.row - note.row) + abs($1.x - note.x) * 4 }
    }

    private func isFree(_ row: Int, in layout: DayFrame) -> Bool {
        !layout.blocked.contains(row) && !placed.values.contains(row)
    }

    private func offset(of id: String, at date: Date) -> CGPoint {
        if let hold, hold.id == id {
            return CGPoint(x: hold.start.x + hold.translation.width, y: hold.start.y + hold.translation.height)
        }
        if let glide = flights[id] { return glide.point(at: date) }
        return rest[id, default: .zero]
    }

    private func drag(_ note: Note, in layout: DayFrame) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard placed[note.id] == nil else { return }
                if hold == nil {
                    let start = offset(of: note.id, at: .now)
                    flights[note.id] = nil
                    stack.removeAll { $0 == note.id }
                    stack.append(note.id)
                    hold = Hold(id: note.id, start: start, finger: value.location)
                }
                if hold?.id == note.id {
                    hold?.translation = value.translation
                    hold?.finger = value.location
                }
            }
            .onEnded { value in release(note, value: value, in: layout) }
    }

    private func release(_ note: Note, value: DragGesture.Value, in layout: DayFrame) {
        guard let current = hold, current.id == note.id else { return }
        let end = offset(of: note.id, at: .now)
        let fling = reduceMotion ? .zero : value.velocity
        if let row = layout.row(at: value.location).flatMap({ nearestFree($0, in: layout) }) {
            dock(note, row: row, from: end, velocity: CGSize(width: fling.width * 0.3, height: fling.height * 0.3), in: layout)
            return
        }
        let base = anchor(note, in: layout)
        var target = CGPoint(
            x: min(max(end.x + fling.width * 0.12, -base.x), layout.size.width - base.x),
            y: min(max(end.y + fling.height * 0.12, -base.y), layout.size.height - base.y)
        )
        if layout.cal.insetBy(dx: 80, dy: 60).contains(CGPoint(x: base.x + target.x, y: base.y + target.y)) { target = current.start }
        guard !reduceMotion else {
            withAnimation(.easeOut(duration: 0.2)) {
                rest[note.id] = target
                hold = nil
            }
            return
        }
        let glide = Glide(from: end, velocity: fling, to: target, response: 0.55, damping: 0.8)
        rest[note.id] = target
        flights[note.id] = glide
        hold = nil
        settle(note.id, glide) { drops += 1 }
    }

    private func dock(_ note: Note, row: Int, from: CGPoint, velocity: CGSize, in layout: DayFrame) {
        let slot = layout.slot(row, note.duration), base = anchor(note, in: layout)
        let target = CGPoint(x: slot.x - base.x, y: slot.y - base.y)
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) {
                placed[note.id] = row
                rest[note.id] = target
                landed.insert(note.id)
                hold = nil
            }
        } else {
            let glide = Glide(from: from, velocity: velocity, to: target, response: 0.4, damping: 0.86)
            rest[note.id] = target
            flights[note.id] = glide
            withAnimation(.spring(duration: 0.4, bounce: 0.12)) {
                placed[note.id] = row
                hold = nil
            }
            settle(note.id, glide) { landed.insert(note.id) }
        }
        refill(after: note, in: layout)
    }

    private func refill(after note: Note, in layout: DayFrame) {
        let shown = Set(notes.map(\.id))
        guard let next = pool.first(where: { !shown.contains($0.id) }), let spot = spot(near: note, in: layout) else { return }
        let fresh = next.at(spot.x, spot.row, spot.x < 0.5 ? -2 : 2, note.depth)
        notes.append(fresh)
        stack.append(fresh.id)
        fall(fresh, after: 0.22, in: layout)
    }

    private func fall(_ note: Note, after delay: Double, response: Double = 0.62, in layout: DayFrame) {
        guard !reduceMotion else { return }
        let glide = Glide(from: CGPoint(x: 0, y: -anchor(note, in: layout).y - 260), velocity: .zero, to: .zero, response: response, damping: 0.72, start: .now + delay)
        flights[note.id] = glide
        falling.insert(note.id)
        Task {
            try? await Task.sleep(for: .seconds(delay + 0.02))
            falling.remove(note.id)
        }
        settle(note.id, glide) { drops += 1 }
    }

    private func settle(_ id: String, _ glide: Glide, landing: @escaping () -> Void) {
        Task {
            await wait(until: glide.landing)
            guard flights[id] == glide else { return }
            landing()
            await wait(until: glide.settled)
            if flights[id] == glide { flights[id] = nil }
        }
    }

    private func wait(until date: Date) async {
        try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
    }
}

private struct NoteCard: View {
    let note: Note
    let index: Int
    let lifted: Bool
    let appeared: Bool
    let block: Bool
    let landed: Bool
    let falling: Bool
    let done: Bool
    let size: CGSize
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TodoCard(title: note.id, source: note.source, detail: note.detail, duration: note.duration, done: done, block: block, size: size, toggle: toggle)
            .rotationEffect(.degrees(block ? 0 : falling ? -note.angle * 3 : note.angle))
            .shadow(color: .black.opacity(block ? 0 : lifted ? 0.3 : 0.16), radius: lifted ? 22 : 10, y: lifted ? 14 : 5)
            .scaleEffect(lifted ? 1.05 : 1)
            .animation(.spring(duration: 0.28, bounce: 0.25), value: lifted)
            .animation(.spring(duration: 0.7, bounce: 0.4), value: falling)
            .keyframeAnimator(initialValue: 1.0, trigger: landed) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(reduceMotion ? 1 : 1.06, duration: 0.12, spring: .snappy)
                SpringKeyframe(1, duration: 0.28, spring: .bouncy)
            }
            .scaleEffect(appeared || reduceMotion ? 1 : 0.8)
            .opacity(appeared ? 1 : 0)
            .animation(appearance, value: appeared)
            .hotReload()
    }

    private var appearance: Animation {
        let delay = Double(index) * 0.06
        return reduceMotion ? .easeOut(duration: 0.3).delay(delay) : .spring(duration: 0.55, bounce: 0.3).delay(delay)
    }
}

private struct Sway: ViewModifier {
    let tilt: Tilt
    let depth: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: tilt.value.width * 4 * depth, y: -tilt.value.height * 4 * depth)
    }
}

private struct Flight: ViewModifier {
    let paused: Bool
    let point: (Date) -> CGPoint

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: paused)) { timeline in
            let point = point(timeline.date)
            content.offset(x: point.x, y: point.y)
        }
    }
}
