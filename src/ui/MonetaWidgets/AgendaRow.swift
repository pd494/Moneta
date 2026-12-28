import Moneta
import SwiftUI
import WidgetKit

struct AgendaRow: View {
    let event: WidgetSnapshot.Event
    let now: Date
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let paint = WidgetPaint(event, scheme: scheme, mode: mode)
        let running = !event.allDay && event.start <= now
        HStack(spacing: 6) {
            Capsule()
                .fill(running ? paint.onSolid : paint.bar)
                .frame(width: Tone.barWidth)
                .padding(.vertical, 5)
                .widgetAccentable()
            Text(event.title)
                .font(.allo(13, weight: 600))
                .lineLimit(1)
                .privacySensitive()
            Spacer(minLength: 2)
            if !event.allDay {
                Text(running ? "Now" : event.start.clock)
                    .font(.allo(11, weight: 600))
                    .opacity(0.75)
                    .fixedSize()
            }
        }
        .foregroundStyle(running ? paint.onSolid : paint.ink)
        .padding(.leading, 5)
        .padding(.trailing, 7)
        .frame(minHeight: 20, maxHeight: 30)
        .background(running ? paint.solid : paint.fill, in: .rect(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(event.spoken)
    }
}

struct TodoRow: View {
    let todo: WidgetSnapshot.Todo
    var lines = 1

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 4.2)
                .strokeBorder(Color.secondary, lineWidth: 1.2)
                .frame(width: Grid.mark, height: Grid.mark)
            Text(todo.title)
                .font(.allo(13, weight: 500))
                .foregroundStyle(Color.primary)
                .lineLimit(lines)
                .privacySensitive()
            Spacer(minLength: 0)
            if let time = todo.time {
                Text(time.clock)
                    .font(.allo(11, weight: 600))
                    .foregroundStyle(Color.violetInk)
                    .widgetAccentable()
                    .fixedSize()
            }
            if let emoji = todo.emoji {
                Text(emoji).font(.system(size: 11)).fixedSize()
            }
        }
        .frame(minHeight: 20, maxHeight: lines > 1 ? 38 : 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([todo.title, todo.time?.clock, todo.category].compactMap(\.self).joined(separator: ", "))
    }
}
