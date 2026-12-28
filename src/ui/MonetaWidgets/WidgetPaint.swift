import Moneta
import SwiftUI
import WidgetKit

struct WidgetPaint {
    private let tone: Tone
    private let colored: Bool

    init(_ event: WidgetSnapshot.Event, mode: WidgetRenderingMode) {
        tone = Tone(hex: event.color ?? "#6F63D9")
        colored = mode == .fullColor
    }

    var fill: Color { colored ? tone.faint : .primary }
    var ink: Color { colored ? tone.onFaint : .black }
}

extension Date {
    var clock: String {
        let minutes = Locale.autoupdatingCurrent.fullDayClock || Calendar.current.component(.minute, from: self) != 0
        return formatted(minutes ? .dateTime.hour().minute() : .dateTime.hour())
    }
}

extension WidgetSnapshot.Event {
    var hours: String {
        if allDay { return "All day" }
        if Calendar.current.isDate(start, inSameDayAs: end), start < end { return (start..<end).formatted(date: .omitted, time: .shortened) }
        let style = end.timeIntervalSince(start) < 86400 ? Date.FormatStyle.dateTime.hour().minute() : .dateTime.weekday().hour().minute()
        return start < end ? "\(start.formatted(style)) – \(end.formatted(style))" : start.formatted(style)
    }

    var spoken: String { [title, hours, calendar].compactMap(\.self).joined(separator: ", ") }
}

struct OpenPrompt: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.allo(15, weight: 600))
            .foregroundStyle(.secondary)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
