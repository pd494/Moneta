import Moneta
import SwiftUI
import WidgetKit

struct Ribbon: View {
    private static let shortest: CGFloat = 5
    private static let readable: CGFloat = 48

    let day: WidgetDay
    var named = false
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Rectangle().fill(mode == .fullColor ? Color.chipFill : .primary.opacity(0.15))
                ForEach(day.ahead) { event in
                    let start = day.share(of: event.start) * space.size.width
                    let width = max(Self.shortest, day.share(of: event.end) * space.size.width - start)
                    block(event, readable: named && width > Self.readable)
                        .frame(width: width)
                        .offset(x: min(start, space.size.width - width))
                }
            }
        }
        .clipShape(.rect(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
    }

    private func block(_ event: WidgetSnapshot.Event, readable: Bool) -> some View {
        let paint = WidgetPaint(event, mode: mode)
        return RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(paint.fill)
            .strokeBorder(mode == .fullColor ? Color.card : .clear, lineWidth: 1)
            .widgetAccentable()
            .overlay(alignment: .leading) {
                if readable {
                    Text(event.title)
                        .font(.allo(11, weight: 600))
                        .foregroundStyle(paint.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .privacySensitive()
                }
            }
    }
}

struct Hours: View {
    private static let step = 3
    private static let room: CGFloat = 32

    let day: WidgetDay

    var body: some View {
        GeometryReader { space in
            ForEach(marks, id: \.self) { mark in
                let place = day.share(of: mark) * space.size.width
                if place < space.size.width - Self.room {
                    Text(mark.formatted(.dateTime.hour())).fixedSize().offset(x: place)
                }
            }
        }
        .font(.allo(10, weight: 600))
        .foregroundStyle(Color.secondary)
        .frame(height: 13)
        .accessibilityHidden(true)
    }

    private var marks: [Date] {
        let calendar = Calendar.current
        let hour = calendar.dateInterval(of: .hour, for: day.date)!.start
        return (1...Int(WidgetDay.reach / 3600)).compactMap { calendar.date(byAdding: .hour, value: $0, to: hour) }
            .filter { calendar.component(.hour, from: $0) % Self.step == 0 }
    }
}

extension WidgetDay {
    var label: String {
        if case .busy = status { "Busy until" } else { "Free until" }
    }

    var until: String {
        switch status {
        case .free(until: nil): "tomorrow"
        case .free(until: let end?), .busy(until: let end):
            end.timeIntervalSince(date) < 86400 ? end.clock : end.formatted(.dateTime.weekday())
        }
    }

    fileprivate func share(of moment: Date) -> CGFloat {
        min(max(moment.timeIntervalSince(date) / Self.reach, 0), 1)
    }
}
