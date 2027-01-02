import Moneta
import SwiftUI

struct EventMenu: View {
    let event: Event
    let ink: Color
    let fill: Color?
    let duplicate: () -> Void

    var body: some View {
        PopupMenu(groups: { [choices] }) {
            Image(systemName: "ellipsis").pill(ink, fill: fill)
        }
        .accessibilityLabel("More")
        .hotReload()
    }

    private var choices: [PopupChoice] {
        let another = PopupChoice(title: "Duplicate", symbol: "plus.square.on.square", run: duplicate)
        let link = event.htmlLink.map { link in PopupChoice(title: "Copy link", symbol: "link") { UIPasteboard.general.string = link } }
        let email = mail.map { mail in PopupChoice(title: "Email guests", symbol: "envelope") { UIApplication.shared.open(mail) } }
        return [another, link, email].compactMap(\.self)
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
}
