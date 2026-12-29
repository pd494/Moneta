import Moneta
import SwiftUI

struct EventMenu: View {
    let event: Event
    let times: EventStore.Sketch
    let ink: Color
    let fill: Color?
    let duplicate: () -> Void

    var body: some View {
        PopupMenu(groups: { [choices] }) {
            Image(systemName: "square.and.arrow.up").pill(ink, fill: fill)
        }
        .accessibilityLabel("Share or duplicate")
        .hotReload()
    }

    private var choices: [PopupChoice] {
        let another = PopupChoice(title: "Duplicate", symbol: "plus.square.on.square", run: duplicate)
        let sharing = PopupChoice(title: "Share", symbol: "square.and.arrow.up") { ShareSheet.show(details) }
        let link = event.htmlLink.map { link in PopupChoice(title: "Copy link", symbol: "link") { UIPasteboard.general.string = link } }
        let email = mail.map { mail in PopupChoice(title: "Email guests", symbol: "envelope") { UIApplication.shared.open(mail) } }
        return [another, link, email, sharing].compactMap(\.self)
    }

    private var mail: URL? {
        let guests = event.otherGuests.map(\.email)
        guard !guests.isEmpty else { return nil }
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = guests.joined(separator: ",")
        mail.queryItems = [URLQueryItem(name: "subject", value: event.summary ?? "")]
        return mail.url
    }

    private var details: String {
        let title = event.summary.flatMap { $0.isEmpty ? nil : $0 } ?? "(No title)"
        return [title, when, event.location, event.videoLink].compactMap(\.self).joined(separator: "\n")
    }

    private var when: String {
        let last = max(times.start, times.allDay ? times.end - 1 : times.end)
        if times.allDay { return (times.start..<last).formatted(.interval.weekday().month().day()) }
        let end = (Calendar.current.isDate(times.start, inSameDayAs: last) ? "" : EventForm.day(last) + ", ") + EventForm.clock(last)
        return EventForm.day(times.start) + ", " + EventForm.clock(times.start) + " \u{2013} " + end
    }
}
