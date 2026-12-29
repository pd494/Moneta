import SwiftUI

struct EventBlock: View {
    let event: CalendarEvent
    var detail = ""
    var chip = false
    let size: CGSize

    var body: some View {
        let todo = event.checkable, done = event.done
        let (points, top, _) = EventPill.text(size, chip: chip)
        let centered = chip || size.height < 24
        EventPill(title: event.label, tone: event.tone, detail: detail, answer: event.answer, chip: chip, done: todo.map { _ in done }, size: size)
            .overlay(alignment: .topLeading) {
                if let todo, size.width >= 80 {
                    Checkbox(done: done, ink: event.tone.ink(event.answer), mark: event.tone.block) { todoStore.toggle(todo) }
                        .scaleEffect(min(1, (size.height - 3) / Grid.mark))
                        .offset(x: Grid.edge + Grid.bar, y: centered ? (size.height - Grid.mark) / 2 : top + (points * 1.25 - Grid.mark) / 2)
                }
            }
            .hotReload()
    }
}
