import Moneta
import SwiftUI
import WidgetKit

struct WidgetPaint {
    let tone: Tone
    let scheme: ColorScheme
    let mode: WidgetRenderingMode

    init(_ event: WidgetSnapshot.Event?, scheme: ColorScheme, mode: WidgetRenderingMode) {
        tone = Tone(hex: event?.color ?? "#6F63D9")
        self.scheme = scheme
        self.mode = mode
    }

    private var colored: Bool { mode == .fullColor }

    var ink: Color {
        guard colored else { return .primary }
        return scheme == .dark ? tone.faint.mix(with: .white, by: 0.72) : tone.ink
    }

    var fill: Color {
        guard colored else { return .primary.opacity(0.12) }
        return tone.faint.opacity(scheme == .dark ? 0.26 : 0.3)
    }

    var bar: Color { colored ? tone.faint : .primary }
    var solid: Color { colored ? tone.faint : .primary.opacity(0.26) }
    var onSolid: Color { colored ? tone.onFaint : .primary }

    var backdrop: Color {
        scheme == .dark ? tone.faint.mix(with: .black, by: 0.74) : tone.faint.mix(with: .white, by: 0.72)
    }
}

extension Color {
    static let accent = Color(light: 0x6F63D9, dark: 0x9D93F5)
    static let surface = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
}

extension Date {
    var clock: String { formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) }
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
