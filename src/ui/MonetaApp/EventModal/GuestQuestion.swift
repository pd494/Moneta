import Moneta
import SwiftUI

extension View {
    func guestQuestion() -> some View {
        onChange(of: eventStore.askingGuests != nil) { _, asking in
            guard asking, let question = eventStore.askingGuests else { return }
            guard !PhoneCalendars.has(question.event.calendar) else {
                return popups.ask(PopupQuestion(title: "Apple Calendar will email the guests", choices: [
                    PopupChoice(title: question.deletes ? "Delete and email" : "Save and email") { eventStore.answerGuests(.all) }
                ]) { eventStore.answerGuests(nil) })
            }
            popups.ask(PopupQuestion(title: "Email the guests?", choices: [
                PopupChoice(title: "Send email") { eventStore.answerGuests(.all) },
                PopupChoice(title: "Don't send") { eventStore.answerGuests(Notify.none) },
            ]) { eventStore.answerGuests(nil) })
        }
        .onChange(of: eventStore.mailing != nil) { _, mailing in
            guard mailing, let write = eventStore.mailing else { return }
            popups.ask(PopupQuestion(title: "Outlook will email the guests", choices: [
                PopupChoice(title: "Save and email") { eventStore.saveAndMail(write) }
            ]) { eventStore.mailing = nil })
        }
    }
}
