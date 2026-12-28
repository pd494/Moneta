import Moneta
import SwiftUI
import WidgetKit

struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextEvent", provider: DayTimeline()) { NextEventView(entry: $0) }
            .configurationDisplayName("Right now")
            .description("How long you're free or busy, and what's next.")
            .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct NextEventView: View {
    private static let prompt = "Open Moneta to see your day"

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        Group {
            if let day = entry.planned {
                switch family {
                case .accessoryInline: Text("\(day.label) \(day.until)")
                case .accessoryRectangular: rectangular(day)
                default: small(day)
                }
            } else if family == .accessoryInline {
                Text("Open Moneta")
            } else {
                OpenPrompt(text: Self.prompt)
            }
        }
        .containerBackground(Color.card, for: .widget)
        .widgetURL(WidgetLink.day(entry.planned?.subject == nil ? entry.planned?.tomorrow?.start ?? entry.date : entry.date).url())
    }

    private func rectangular(_ day: WidgetDay) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(day.label) \(day.until)").font(.allo(15, weight: 700)).minimumScaleFactor(0.8).widgetAccentable()
            Text(next(day)).font(.allo(13, weight: 500)).privacySensitive()
            Ribbon(day: day).frame(height: 10)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func small(_ day: WidgetDay) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(day.label).font(.allo(13, weight: 600)).foregroundStyle(Color.secondary)
            Text(day.until.prefix(1).uppercased() + day.until.dropFirst())
                .font(.allo(32, weight: 700, digits: true))
                .minimumScaleFactor(0.6)
                .widgetAccentable()
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if let event = day.subject ?? day.tomorrow {
                    Circle().fill(WidgetPaint(event, mode: mode).fill).frame(width: 8, height: 8).widgetAccentable()
                }
                Text(next(day)).font(.allo(13, weight: 600)).privacySensitive()
            }
            Ribbon(day: day).frame(height: 16).padding(.top, 9)
        }
        .lineLimit(1)
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func next(_ day: WidgetDay) -> String {
        if let event = day.subject { return event.title }
        return day.tomorrow.map { "\($0.start.clock) \($0.title)" } ?? "Nothing planned"
    }
}
