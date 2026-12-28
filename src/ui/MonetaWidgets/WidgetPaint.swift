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
    var clock: String { clock(in: .current, short: true) }
}

extension WidgetSnapshot.Event {
    var hours: String {
        if allDay { return "All day" }
        let days = end.timeIntervalSince(start) >= 86400
        let times = [start, end].map { (days ? $0.formatted(.dateTime.weekday()) + " " : "") + $0.clock }
        return start < end ? times.joined(separator: " – ") : start.clock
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
