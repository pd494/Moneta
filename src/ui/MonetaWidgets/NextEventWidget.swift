import Moneta
import SwiftUI
import WidgetKit

struct NextEventWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextEvent", provider: DayTimeline()) { NextEventView(entry: $0) }
            .configurationDisplayName("Next event")
            .description("What's on now and what comes after it.")
            .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct NextEventView: View {
    private static let prompt = "Open Moneta to see your day"
    private static let quiet = "Nothing else today"

    let entry: DayEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    private var event: WidgetSnapshot.Event? { entry.planned?.headline }
    private var paint: WidgetPaint { WidgetPaint(event, scheme: scheme, mode: mode) }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: inline
            case .accessoryRectangular: rectangular
            default: small
            }
        }
        .containerBackground(for: .widget) { paint.backdrop }
        .widgetURL(WidgetLink.day(event == nil ? entry.planned?.tomorrow?.start ?? entry.date : entry.date).url())
    }

    @ViewBuilder private var inline: some View {
        if let event {
            Text(event.allDay ? event.title : "\(event.start.clock) \(event.title)").privacySensitive()
        } else {
            Text(entry.planned == nil ? "Open Moneta" : Self.quiet)
        }
    }

    @ViewBuilder private var rectangular: some View {
        if let event {
            HStack(spacing: 7) {
                Capsule().frame(width: 3).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.hours)
                        .font(.allo(13, weight: 600))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .widgetAccentable()
                    Text(event.title)
                        .font(.allo(15, weight: 700))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .privacySensitive()
                }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else if let day = entry.planned {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.quiet).font(.allo(15, weight: 700)).minimumScaleFactor(0.8).widgetAccentable()
                if let tomorrow = day.tomorrow {
                    Text("Tomorrow \(tomorrow.start.clock)").font(.allo(13, weight: 500))
                    Text(tomorrow.title).font(.allo(13, weight: 500)).privacySensitive()
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }

    @ViewBuilder private var small: some View {
        if let day = entry.planned {
            VStack(alignment: .leading, spacing: 0) {
                Text(event.map(label) ?? "Today")
                    .font(.allo(13, weight: 700))
                    .opacity(0.75)
                    .widgetAccentable()
                Text(event?.title ?? Self.quiet)
                    .font(.allo(19, weight: 700))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)
                    .layoutPriority(1)
                    .privacySensitive(event != nil)
                if let event, !event.allDay {
                    Text(event.hours)
                        .font(.allo(12, weight: 600))
                        .opacity(0.75)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.top, 3)
                }
                Spacer(minLength: 4)
                if let then = day.then {
                    follower("Then \(then.start.clock)", then)
                } else if day.timed.isEmpty, let tomorrow = day.tomorrow {
                    follower("Tomorrow \(tomorrow.start.clock)", tomorrow)
                }
            }
            .foregroundStyle(paint.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .combine)
        } else {
            OpenPrompt(text: Self.prompt)
        }
    }

    private func label(_ event: WidgetSnapshot.Event) -> String {
        if event.allDay { return "All day" }
        return event.start <= entry.date ? "Now" : "Next"
    }

    private func follower(_ time: String, _ event: WidgetSnapshot.Event) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(time).font(.allo(11, weight: 600)).opacity(0.75)
            Text(event.title).font(.allo(12, weight: 600)).privacySensitive()
        }
        .lineLimit(1)
    }
}
