import Moneta
import SwiftUI

extension LiveEvent {
    var tone: Tone { Tone(hex: color) }

    var hours: String { (start..<end).formatted(date: .omitted, time: .shortened) }

    var symbol: String { call != nil ? "video.fill" : isTodo ? "checkmark" : "calendar" }

    var detail: String { [hours, place].compactMap(\.self).joined(separator: " · ") }
}

struct LiveMark: View {
    let event: LiveEvent
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(event.tone.faint)
            .overlay {
                Image(systemName: event.symbol)
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(event.tone.onFaint)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .hotReload()
    }
}

struct LiveLeading: View {
    private static let titleWidth: CGFloat = 64

    let state: EventActivity.ContentState
    var narrow = false

    var body: some View {
        HStack(spacing: 5) {
            LiveMark(event: state.event)
            if state.showsTitle, !narrow {
                Text(state.event.title)
                    .font(.allo(13, weight: 600))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: Self.titleWidth, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .privacySensitive()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.event.title)
        .hotReload()
    }
}

struct LiveClock: View {
    private static let hour: TimeInterval = 3600

    let state: EventActivity.ContentState
    var over = false
    let size: CGFloat

    var body: some View {
        Group {
            if over {
                Text("Over")
            } else if state.started {
                Text(timerInterval: state.event.start...state.event.end, countsDown: true)
            } else {
                Text(state.event.start, style: .timer)
            }
        }
        .font(.allo(size, weight: 700, digits: true))
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(width: size * (long ? 4.1 : 3.1), alignment: .trailing)
        .hotReload()
    }

    private var long: Bool {
        !over && (state.started ? state.event.end : state.event.start).timeIntervalSinceNow >= Self.hour
    }
}
