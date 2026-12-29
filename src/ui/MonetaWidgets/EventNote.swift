import Moneta
import SwiftUI
import WidgetKit

struct EventNote: View {
    let event: WidgetSnapshot.Event
    var time: String?
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(WidgetPaint(event, mode: mode).fill).frame(width: 8, height: 8).widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.allo(13, weight: 600)).foregroundStyle(Color.primary).privacySensitive()
                Text(time ?? event.hours).font(.allo(12, weight: 500)).foregroundStyle(Color.secondary).minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(event.spoken)
    }
}

struct TodoChip: View {
    let todo: WidgetSnapshot.Todo
    let late: Bool
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        HStack(spacing: 5) {
            CategoryDot(color: todo.color, size: 8)
            Text(todo.title).foregroundStyle(late ? Color.secondary : Color.primary).privacySensitive()
        }
        .font(.allo(12, weight: 600))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 27)
        .background(mode == .fullColor ? Color.chipFill : .primary.opacity(0.12), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([todo.title, late ? "overdue" : todo.time?.clock, todo.category].compactMap(\.self).joined(separator: ", "))
    }
}

struct CategoryDot: View {
    let color: String?
    let size: CGFloat
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if let color {
            Circle().fill(mode == .fullColor ? Tone(hex: color).faint : .primary).frame(width: size, height: size).widgetAccentable()
        }
    }
}

struct Pairs<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let spacing: CGFloat
    @ViewBuilder let cell: (Item) -> Cell

    var body: some View {
        VStack(spacing: spacing) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { first in
                HStack(spacing: 12) {
                    cell(items[first]).frame(maxWidth: .infinity, alignment: .leading)
                    if first + 1 < items.count {
                        cell(items[first + 1]).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
            }
        }
    }
}
