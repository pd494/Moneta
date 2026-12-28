import Moneta
import SwiftUI
import WidgetKit

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: DayTimeline()) { TodayView(entry: $0) }
            .configurationDisplayName("Today")
            .description("The rest of today's events and your open to-dos.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TodayView: View {
    private static let gap: CGFloat = 3
    private static let mediumRows = 3
    private static let largeRows = 8
    private static let largeTodos = 3

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let day = entry.planned {
                VStack(alignment: .leading, spacing: 6) {
                    header(day)
                    content(day)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                OpenPrompt(text: "Open Moneta to see your day")
            }
        }
        .containerBackground(Color.card, for: .widget)
        .widgetURL(WidgetLink.day(entry.date).url())
    }

    private func header(_ day: WidgetDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(day.date.formatted(.dateTime.weekday(.wide)))
            Text(day.date.formatted(.dateTime.day())).foregroundStyle(Color.violetInk).widgetAccentable()
            Spacer(minLength: 8)
            if day.timed.isEmpty, !day.unplannedTodos.isEmpty {
                Text("No more events").font(.allo(12, weight: 500)).foregroundStyle(.secondary)
            }
        }
        .font(.allo(15, weight: 700))
        .lineLimit(1)
        .frame(height: 18)
    }

    @ViewBuilder private func content(_ day: WidgetDay) -> some View {
        let events = day.allDay.count + day.timed.count, todos = day.unplannedTodos.count
        if events == 0, todos == 0 {
            quiet(day)
        } else if family == .systemLarge {
            let room = max(Self.largeRows - min(todos, Self.largeTodos), 1)
            agenda(day, rows: min(events, room))
            self.todos(day, rows: Self.largeRows - min(events, room))
        } else {
            HStack(alignment: .top, spacing: 12) {
                agenda(day, rows: Self.mediumRows)
                self.todos(day, rows: Self.mediumRows)
            }
        }
    }

    private func quiet(_ day: WidgetDay) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nothing else today").font(.allo(19, weight: 700))
            if let tomorrow = day.tomorrow {
                HStack(spacing: 5) {
                    Text("Tomorrow \(tomorrow.start.clock)").foregroundStyle(.secondary).fixedSize()
                    Text(tomorrow.title).privacySensitive()
                }
                .font(.allo(13, weight: 600))
                .lineLimit(1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    @ViewBuilder private func agenda(_ day: WidgetDay, rows: Int) -> some View {
        let shown = day.agenda(rows: rows), hidden = day.allDay.count + day.timed.count - shown.count
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: Self.gap) {
                ForEach(shown) { AgendaRow(event: $0, now: day.date) }
                more(hidden)
            }
        }
    }

    @ViewBuilder private func todos(_ day: WidgetDay, rows: Int) -> some View {
        let todos = day.unplannedTodos
        if !todos.isEmpty {
            Link(destination: WidgetLink.todos.url()) {
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(todos.prefix(rows)) { TodoRow(todo: $0) }
                    more(todos.count - rows)
                }
            }
        }
    }

    @ViewBuilder private func more(_ count: Int) -> some View {
        if count > 0 {
            Text("+\(count) more").font(.allo(11, weight: 600)).foregroundStyle(Color.secondary).frame(height: 14)
        }
    }
}
