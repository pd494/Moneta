import Moneta
import SwiftUI

extension View {
    func guestQuestion() -> some View {
        onChange(of: eventStore.askingGuests != nil) { _, asking in
            guard asking, let news = eventStore.askingGuests?.news else { return }
            popups.ask(PopupQuestion(title: "Email the guests?", message: news.message, choices: [
                PopupChoice(title: "Send email") { eventStore.answerGuests(.all) },
                PopupChoice(title: "Don't send") { eventStore.answerGuests(Notify.none) },
            ]) { eventStore.answerGuests(nil) })
        }
        .onChange(of: eventStore.mailing != nil) { _, mailing in
            guard mailing, let write = eventStore.mailing else { return }
            popups.ask(PopupQuestion(title: "Outlook will email the guests", message: "It always does for this change. Nothing is saved yet.", choices: [
                PopupChoice(title: "Save and email") { eventStore.saveAndMail(write) }
            ]) { eventStore.mailing = nil })
        }
    }
}

extension GuestNews {
    var message: String {
        let changes = details.map(\.name).formatted(.list(type: .and))
        return "Let \(guests) \(guests == 1 ? "guest" : "guests") know " + (details.isEmpty ? "it was deleted." : "the \(changes) changed.")
    }
}

private extension GuestNews.Detail {
    var name: String {
        switch self {
        case .title: "title"
        case .time: "time"
        case .place: "place"
        case .notes: "notes"
        case .videoLink: "video link"
        case .guests: "guest list"
        }
    }
}
