import Moneta
import SwiftUI

extension LiveEvent {
    var tone: Tone { Tone(hex: color) }

    var hours: String { (start..<end).formatted(date: .omitted, time: .shortened) }

    var symbol: String { call != nil ? "video.fill" : "calendar" }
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

struct LiveCheck: View {
    let done: Bool
    let size: CGFloat
    var ink = Color.muted.opacity(0.8)

    var body: some View {
        let box = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        box
            .strokeBorder(done ? Color.clear : ink, lineWidth: max(1.2, size * 0.06))
            .background(done ? Color.violet : .clear, in: box)
            .overlay {
                if done {
                    Image(systemName: "checkmark").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .hotReload()
    }
}

struct LiveLeading: View {
    private static let widest: CGFloat = 64

    let state: EventActivity.ContentState
    var narrow = false

    var body: some View {
        HStack(spacing: 5) {
            if state.event.todo != nil {
                LiveCheck(done: state.done == true, size: 19, ink: .white.opacity(0.85))
            } else {
                LiveMark(event: state.event)
            }
            if state.showsTitle, !narrow {
                Text(state.event.title)
                    .font(.allo(13, weight: 600))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: titleWidth, alignment: .leading)
                    .privacySensitive()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.event.title)
        .hotReload()
    }

    private var titleWidth: CGFloat {
        min(Self.widest, state.event.title.size(withAttributes: [.font: UIFont.allo(13, weight: 600)]).width.rounded(.up))
    }
}

struct LiveClock: View {
    private static let hour: TimeInterval = 3600

    let state: EventActivity.ContentState
    var stale = false
    let size: CGFloat

    var body: some View {
        Group {
            if stale {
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
        let length = state.event.end.timeIntervalSince(state.event.start)
        return state.started ? state.event.end.timeIntervalSinceNow >= Self.hour : max(length, state.event.start.timeIntervalSinceNow) >= Self.hour
    }
}
