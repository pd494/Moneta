import Moneta
import SwiftUI

extension View {
    func guestQuestion() -> some View {
        alert(
            "Email the guests?",
            isPresented: Binding { eventStore.askingGuests != nil } set: { if !$0 { eventStore.answerGuests(nil) } },
            presenting: eventStore.askingGuests
        ) { _ in
            Button("Send email") { eventStore.answerGuests(.all) }
            Button("Don't send") { eventStore.answerGuests(Notify.none) }
            Button("Cancel", role: .cancel) { eventStore.answerGuests(nil) }
        } message: { question in
            Text(question.news.message)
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
