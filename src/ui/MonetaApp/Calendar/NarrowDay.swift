import SwiftUI

struct NarrowDay: View {
    private struct Block {
        let event: CalendarEvent
        let pill: EventPill.Narrow
        let frame: CGRect
        let ring: CGFloat
        let faint: Bool
    }

    let slots: [Slot]
    let width: CGFloat
    let scaled: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let blocks = blocks
        TimelineView(.explicit(slots.map(\.event.end).sorted())) { _ in
            Canvas { context, _ in
                for block in blocks { draw(block, in: context) }
            }
        }
        .contentShape(Blocks(frames: blocks.map(\.frame)))
        .onTapGesture(coordinateSpace: .local) { point in
            if let block = blocks.last(where: { $0.frame.contains(point) }) { eventStore.open(block.event) }
        }
        .accessibilityChildren {
            ZStack(alignment: .topLeading) {
                ForEach(blocks, id: \.event.key) { block in
                    Color.clear
                        .frame(width: block.frame.width, height: block.frame.height)
                        .speaks(block.event)
                        .accessibilityAction { eventStore.open(block.event) }
                        .offset(x: block.frame.minX, y: block.frame.minY)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .hotReload()
    }

    private var blocks: [Block] {
        slots.map { slot in
            let event = slot.event, done = event.done
            let frame = CGRect(x: width * slot.left, y: slot.top * scaled + GridPage.gap,
                               width: max(0, width * slot.width - 2), height: max((slot.bottom - slot.top) * scaled - 2 * GridPage.gap, GridPage.shortest))
            let pill = EventPill(title: event.label, tone: event.tone, detail: event.duration, answer: event.answer, done: event.todo.map { _ in done }, size: frame.size)
            return Block(event: event, pill: EventPill.Narrow(pill, scheme), frame: frame, ring: slot.stacked ? 1 : 0, faint: event.answer == .declined || event.todo != nil && done)
        }
    }

    private func draw(_ block: Block, in context: GraphicsContext) {
        let ring = block.frame.insetBy(dx: -block.ring, dy: -block.ring)
        context.fill(Path(roundedRect: ring, cornerRadius: EventPill.radius(block.frame.height) + block.ring, style: .continuous), with: .color(.canvas))
        var context = context
        context.opacity = (block.faint ? 0.5 : 1) * (block.event.end <= .now ? CalendarEvent.over : 1)
        context.translateBy(x: block.frame.minX, y: block.frame.minY)
        context.clip(to: Path(CGRect(origin: .zero, size: block.frame.size)))
        if context.opacity < 1 {
            context.drawLayer { block.pill.draw(in: $0, block.frame.size) }
        } else {
            block.pill.draw(in: context, block.frame.size)
        }
    }
}

private struct Blocks: Shape {
    let frames: [CGRect]

    func path(in rect: CGRect) -> Path { Path { path in frames.forEach { path.addRect($0) } } }
}
