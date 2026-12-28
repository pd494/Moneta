import ActivityKit
import Moneta
import SwiftUI
import WidgetKit

struct LiveEventWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivity.self) { context in
            LockScreenEvent(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.card)
                .activitySystemActionForegroundColor(Color.cardInk)
                .widgetURL(context.state.link.url())
        } dynamicIsland: { context in
            let state = context.state
            let tone = state.event.tone
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveMark(event: state.event, size: 30).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveCountdown(state: state, stale: context.isStale, size: 20).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            LiveWords(state: state)
                            if !(context.isStale && state.started) { JoinPill(event: state.event) }
                        }
                        LiveProgress(event: state.event)
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }
            } compactLeading: {
                if #available(iOS 27, *) { CompactLeading(state: state) } else { LiveLeading(state: state) }
            } compactTrailing: {
                LiveClock(state: state, stale: context.isStale, size: 14).foregroundStyle(.white)
            } minimal: {
                LiveRing(state: state, stale: context.isStale)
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
                LiveMark(event: state.event, size: 38)
                LiveWords(state: state)
                LiveCountdown(state: state, stale: stale, size: 22)
            }
            HStack(spacing: 14) {
                LiveProgress(event: state.event)
                if !(stale && state.started) { JoinPill(event: state.event) }
            }
        }
        .padding(16)
    }
}

private struct LiveWords: View {
    let state: EventActivity.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.event.title).font(.allo(16, weight: 700)).foregroundStyle(.primary).lineLimit(2).privacySensitive()
            Text(state.detail).font(.allo(13, weight: 500)).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LiveCountdown: View {
    let state: EventActivity.ContentState
    let stale: Bool
    let size: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            LiveClock(state: state, stale: stale, size: size).foregroundStyle(.primary)
            if state.started != stale { Text("left").font(.allo(12, weight: 500)).foregroundStyle(.secondary) }
        }
    }
}

private struct LiveProgress: View {
    let event: LiveEvent

    var body: some View {
        ProgressView(timerInterval: event.start...event.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
            .progressViewStyle(.linear)
            .tint(event.tone.faint)
            .accessibilityHidden(true)
    }
}

private struct LiveRing: View {
    let state: EventActivity.ContentState
    let stale: Bool

    var body: some View {
        let event = state.event
        ZStack {
            if stale, state.started {
                Circle().strokeBorder(event.tone.faint.opacity(0.4), lineWidth: 3)
            } else {
                ProgressView(timerInterval: event.start...event.end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(event.tone.faint)
            }
            Image(systemName: event.symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(event.title)
    }
}

private struct JoinPill: View {
    let event: LiveEvent

    var body: some View {
        if event.call != nil {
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
