import Moneta
import SwiftUI

struct EventMenu: View {
    let event: Event
    let times: EventStore.Sketch
    let accent: Color
    let duplicate: () -> Void

    var body: some View {
        PopupMenu(groups: { [choices] }) {
            Image(systemName: "ellipsis").pill(accent)
        }
        .accessibilityLabel("More")
        .hotReload()
    }

    private var choices: [PopupChoice] {
        let another = PopupChoice(title: "Duplicate", symbol: "plus.square.on.square", run: duplicate)
        let sharing = PopupChoice(title: "Share", symbol: "square.and.arrow.up", run: share)
        guard let link = event.htmlLink else { return [another, sharing] }
        return [another, PopupChoice(title: "Copy link", symbol: "link") { UIPasteboard.general.string = link }, sharing]
    }

    private func share() {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.rootViewController?.present(UIActivityViewController(activityItems: [details], applicationActivities: nil), animated: true)
    }

    private var details: String {
        let title = event.summary.flatMap { $0.isEmpty ? nil : $0 } ?? "(No title)"
        return [title, when, event.location, event.videoLink].compactMap(\.self).joined(separator: "\n")
    }

    private var when: String {
        let last = max(times.start, times.allDay ? times.end - 1 : times.end)
        let days = Date.IntervalFormatStyle.interval.weekday().month().day()
        return (times.start..<last).formatted(times.allDay ? days : days.hour().minute())
    }
}
