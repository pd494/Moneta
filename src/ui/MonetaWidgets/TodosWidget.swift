import Moneta
import SwiftUI
import WidgetKit

struct TodosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Todos", provider: DayTimeline()) { TodosView(entry: $0) }
            .configurationDisplayName("Next to-do")
            .description("One to-do at a time, and how many wait behind it.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct TodosView: View {
    private static let chips = 4
    private static let boxes = 6
    private static let prompt = "Open Moneta to see your to-dos"

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            default: home
            }
        }
        .containerBackground(Color.card, for: .widget)
        .widgetURL(WidgetLink.todos.url())
    }

    private func empty(_ day: WidgetDay) -> String { day.finishedTodos ? "All done for today" : "No to-dos today" }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let count = entry.listed?.todos.count, count > 0 {
                VStack(spacing: -2) {
                    Text(count, format: .number).font(.allo(22, weight: 700, digits: true)).widgetAccentable()
                    Text(count == 1 ? "to-do" : "to-dos").font(.allo(10, weight: 600))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(6)
            } else {
                Image(systemName: entry.listed == nil ? "checklist" : "checkmark").font(.system(size: 20, weight: .semibold)).widgetAccentable()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.listed.map { $0.todos.isEmpty ? empty($0) : "\($0.todos.count) open to-dos" } ?? Self.prompt)
    }

    @ViewBuilder private var rectangular: some View {
        if let day = entry.listed {
            VStack(alignment: .leading, spacing: 1) {
                if let first = day.todos.first {
                    Text(label(first, day)).font(.allo(13, weight: 700)).widgetAccentable()
                    Text(first.title).font(.allo(15, weight: 600)).lineLimit(day.todos.count > 1 ? 1 : 2).privacySensitive()
                    if day.todos.count > 1 { Text("\(day.todos.count - 1) more").font(.allo(13, weight: 500)).opacity(0.75) }
                } else {
                    Text(empty(day)).font(.allo(15, weight: 700)).minimumScaleFactor(0.8).widgetAccentable()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }

    @ViewBuilder private var home: some View {
        if let day = entry.listed {
            if let first = day.todos.first {
                let waiting = day.todos.dropFirst()
                HStack(spacing: 14) {
                    focus(first, waiting: waiting.count, day)
                    if family == .systemMedium, !waiting.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(waiting.prefix(Self.chips)) { TodoChip(todo: $0, late: day.late.contains($0.id)) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundStyle(Color.violetInk).widgetAccentable()
                    Text(empty(day)).font(.allo(20, weight: 700)).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }

    private func focus(_ todo: WidgetSnapshot.Todo, waiting: Int, _ day: WidgetDay) -> some View {
        let late = day.late.contains(todo.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label(todo, day)).font(.allo(13, weight: 600)).foregroundStyle(late ? Color.secondary : Color.violetInk).widgetAccentable()
                Spacer(minLength: 4)
                if let emoji = todo.emoji { Text(emoji).font(.system(size: 17)) }
            }
            .frame(height: 20)
            Text(todo.title)
                .font(.allo(20, weight: 700))
                .foregroundStyle(late ? Color.secondary : Color.primary)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .privacySensitive()
            Spacer(minLength: 0)
            if waiting > 0 {
                HStack(spacing: 4) {
                    ForEach(0..<min(waiting, Self.boxes), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3).strokeBorder(Color.violetInk, lineWidth: 1.4).frame(width: 9, height: 9)
                    }
                    Text("\(waiting) more").font(.allo(12, weight: 600)).foregroundStyle(Color.secondary).lineLimit(1).fixedSize().padding(.leading, 3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func label(_ todo: WidgetSnapshot.Todo, _ day: WidgetDay) -> String {
        todo.time?.clock ?? (day.late.contains(todo.id) ? "Left over" : "Next up")
    }
}
