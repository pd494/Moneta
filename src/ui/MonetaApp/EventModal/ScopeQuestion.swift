import Moneta
import SwiftUI

extension View {
    func scopeQuestion() -> some View {
        onChange(of: eventStore.asking != nil) { _, asking in
            if asking, let question = eventStore.asking { popups.ask(question.popup) }
        }
        .alert("Email the guests?", isPresented: Binding { eventStore.mailing != nil } set: { if !$0 { eventStore.mailing = nil } }, presenting: eventStore.mailing) { write in
            Button("Save and email") { eventStore.saveAndMail(write) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Outlook always emails guests about this change. Nothing is saved yet.")
        }
    }
}

@MainActor private extension EventStore.Question {
    var popup: PopupQuestion {
        let (title, destructive) = switch action {
        case .delete: ("Delete a repeating event", true)
        case .respond: ("Answer a repeating event", false)
        case .edit: ("Change a repeating event", false)
        }
        let names: [(Scope, String)] = [(.this, "This event"), (.following, "This and following events"), (.all, "All events")]
        let choices = names.filter { scopes.contains($0.0) }.map { scope, name in
            PopupChoice(title: name, destructive: destructive) { eventStore.answer(scope) }
        }
        return PopupQuestion(title: title, choices: choices) { eventStore.answer(nil) }
    }
}
