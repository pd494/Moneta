import Moneta
import SwiftUI
import WidgetKit

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: DayTimeline()) { TodayView(entry: $0) }
            .configurationDisplayName("Next 12 hours")
            .description("The hours ahead, what fills them and your to-dos.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TodayView: View {
    private static let largeRows = 5
    private static let eventRows = 3

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let day = entry.planned {
                let large = family == .systemLarge
                VStack(alignment: .leading, spacing: 0) {
                    header(day, counted: !large)
                    Ribbon(day: day, named: true).frame(height: large ? 52 : 34).padding(.top, 10)
                    Hours(day: day).padding(.top, 4)
                    if large { details(day) } else {
                        Spacer(minLength: 2)
                        notes(day, rows: 1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                OpenPrompt(text: "Open Moneta to see your day")
            }
        }
        .containerBackground(Color.card, for: .widget)
        .widgetURL(WidgetLink.day(entry.date).url())
    }

    private func header(_ day: WidgetDay, counted: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(day.label).foregroundStyle(Color.secondary)
            Text(day.until).widgetAccentable()
            Spacer(minLength: 8)
            if counted, !day.unplannedTodos.isEmpty {
                Link(destination: WidgetLink.todos.url()) { count(day).font(.allo(13, weight: 700)).foregroundStyle(Color.violetInk) }
            }
        }
        .font(.allo(20, weight: 700, digits: true))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder private func notes(_ day: WidgetDay, rows: Int) -> some View {
        if day.agenda.isEmpty {
            if let tomorrow = day.tomorrow {
                EventNote(event: tomorrow, time: "Tomorrow \(tomorrow.start.clock)")
            } else {
                Text("Nothing planned").font(.allo(13, weight: 600)).foregroundStyle(Color.secondary)
            }
        } else {
            Pairs(items: Array(day.agenda.prefix(rows * 2)), spacing: 10) { EventNote(event: $0) }
        }
    }

    @ViewBuilder private func details(_ day: WidgetDay) -> some View {
        let todos = day.unplannedTodos
        let wanted = max(1, (day.agenda.count + 1) / 2)
        let rows = min(wanted, todos.isEmpty ? Self.largeRows : todos.count > 4 ? 2 : Self.eventRows)
        notes(day, rows: rows).padding(.top, 14)
        Spacer(minLength: 8)
        if !todos.isEmpty {
            Link(destination: WidgetLink.todos.url()) {
                VStack(alignment: .leading, spacing: 8) {
                    count(day).font(.allo(13, weight: 600)).foregroundStyle(Color.secondary)
                    Pairs(items: Array(todos.prefix((Self.largeRows - rows) * 2)), spacing: 6) { TodoChip(todo: $0, late: day.late.contains($0.id)) }
                }
            }
        }
    }

    private func count(_ day: WidgetDay) -> Text {
        let count = day.unplannedTodos.count
        return Text(count == 1 ? "1 to-do" : "\(count) to-dos")
    }
}
