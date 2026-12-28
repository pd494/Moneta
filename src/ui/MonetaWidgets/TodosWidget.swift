import Moneta
import SwiftUI
import WidgetKit

struct TodosWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Todos", provider: DayTimeline()) { TodosView(entry: $0) }
            .configurationDisplayName("To-dos")
            .description("The to-dos that are open today.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct TodosView: View {
    private static let rows = 4
    private static let prompt = "Open Moneta to see your to-dos"

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            default: list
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
                if day.todos.isEmpty {
                    Text(empty(day)).font(.allo(15, weight: 700)).minimumScaleFactor(0.8).widgetAccentable()
                } else {
                    Text("To-dos \(day.todos.count)").font(.allo(13, weight: 700)).widgetAccentable()
                    ForEach(day.todos.prefix(2)) { todo in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1.2).frame(width: 10, height: 10)
                            Text(todo.title).font(.allo(14, weight: 500)).privacySensitive()
                        }
                    }
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }

    @ViewBuilder private var list: some View {
        if let day = entry.listed {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("To-dos")
                    if !day.todos.isEmpty {
                        Text(day.todos.count, format: .number).foregroundStyle(Color.violetInk).widgetAccentable()
                    }
                }
                .font(.allo(15, weight: 700))
                .frame(height: 18)
                if day.todos.isEmpty {
                    Text(empty(day))
                        .font(.allo(19, weight: 700))
                        .minimumScaleFactor(0.8)
                        .frame(maxHeight: .infinity, alignment: .center)
                } else {
                    VStack(spacing: 0) {
                        ForEach(day.todos.prefix(Self.rows)) { TodoRow(todo: $0, lines: day.todos.count < 3 ? 2 : 1) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }
}
