import ActivityKit
import AppIntents
import Moneta
import SwiftUI
import WidgetKit

struct LiveEventWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivity.self) { context in
            let _ = LiveDrawing.mark(context.state.event)
            LockScreenEvent(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.card)
                .activitySystemActionForegroundColor(Color.cardInk)
                .widgetURL(context.state.link.url())
        } dynamicIsland: { context in
            let state = context.state
            LiveDrawing.mark(state.event)
            let tone = state.event.tone
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveTile(state: state, size: 30).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveCountdown(state: state, stale: context.isStale, size: 20).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            LiveWords(state: state)
                            JoinPill(state: state, stale: context.isStale)
                            CloseButton()
                        }
                        LiveProgress(event: state.event).progressViewStyle(.linear)
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }
            } compactLeading: {
                if context.isStale {
                    EmptyView()
                } else if #available(iOS 27, *) {
                    CompactLeading(state: state)
                } else {
                    LiveLeading(state: state)
                }
            } compactTrailing: {
                if !context.isStale { LiveClock(state: state, size: 14).foregroundStyle(.white) }
            } minimal: {
                if !context.isStale { LiveRing(state: state) }
            }
            .widgetURL(state.link.url())
            .keylineTint(tone.faint)
        }
    }
}

@available(iOS 27, *)
private struct CompactLeading: View {
    let state: EventActivity.ContentState
    @Environment(\.isDynamicIslandLimitedInWidth) private var narrow

    var body: some View { LiveLeading(state: state, narrow: narrow) }
}

private struct LockScreenEvent: View {
    let state: EventActivity.ContentState
    let stale: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                LiveTile(state: state, size: 38)
                LiveWords(state: state)
                LiveCountdown(state: state, stale: stale, size: 22)
            }
            HStack(spacing: 14) {
                LiveProgress(event: state.event).progressViewStyle(.linear)
                JoinPill(state: state, stale: stale)
            }
        }
        .padding(16)
    }
}

private struct LiveTile: View {
    let state: EventActivity.ContentState
    let size: CGFloat

    var body: some View {
        if let todo = state.event.todo {
            Toggle(isOn: state.done == true, intent: FinishTodo(todo, of: state.event.id)) { EmptyView() }
                .toggleStyle(LiveCheckStyle(size: (size * 0.85).rounded()))
                .padding((size - LiveCheckStyle.reach) / 2)
                .accessibilityLabel("Complete \(state.event.title)")
        } else {
            LiveMark(event: state.event, size: size)
        }
    }
}

private struct LiveCheckStyle: ToggleStyle {
    static let reach: CGFloat = 44

    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        LiveCheck(done: configuration.isOn, size: size)
            .frame(width: Self.reach, height: Self.reach)
            .contentShape(.rect)
    }
}

private struct LiveWords: View {
    let state: EventActivity.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.event.title)
                .font(.allo(16, weight: 700))
                .strikethrough(done)
                .foregroundStyle(done ? HierarchicalShapeStyle.secondary : .primary)
                .lineLimit(2)
                .privacySensitive()
            Text(state.detail).font(.allo(13, weight: 500)).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var done: Bool { state.done == true }
}

private struct LiveCountdown: View {
    let state: EventActivity.ContentState
    let stale: Bool
    let size: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            LiveClock(state: state, stale: stale, size: size).foregroundStyle(.primary)
            if !stale {
                Text(state.started ? "left" : "from start").font(.allo(12, weight: 500)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LiveProgress: View {
    let event: LiveEvent

    var body: some View {
        ProgressView(timerInterval: event.start...event.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            .tint(event.tone.faint)
            .accessibilityHidden(true)
    }
}

private struct LiveRing: View {
    let state: EventActivity.ContentState

    var body: some View {
        let event = state.event
        ZStack {
            LiveProgress(event: event).progressViewStyle(.circular)
            if event.todo != nil {
                LiveCheck(done: state.done == true, size: 10, ink: .white.opacity(0.85))
            } else {
                Image(systemName: event.symbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(event.title)
    }
}

private struct JoinPill: View {
    let state: EventActivity.ContentState
    let stale: Bool

    var body: some View {
        let event = state.event
        if event.call != nil, !stale {
            Link(destination: WidgetLink.join(event.id).url()) {
                Text("Join")
                    .font(.allo(15, weight: 700))
                    .foregroundStyle(event.tone.onFaint)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .background(event.tone.faint, in: .capsule)
            }
            .accessibilityLabel("Join the call")
        }
    }
}

private struct CloseButton: View {
    private static let size: CGFloat = 36
    private static let reach: CGFloat = 44

    var body: some View {
        Button(intent: HideLive()) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: Self.size, height: Self.size)
                .background(.white.opacity(0.14), in: .circle)
                .frame(width: Self.reach, height: Self.reach)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding((Self.size - Self.reach) / 2)
        .accessibilityLabel("Close")
    }
}
