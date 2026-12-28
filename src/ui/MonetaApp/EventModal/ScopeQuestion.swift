import Moneta
import SwiftUI

extension View {
    func scopeQuestion() -> some View {
        onChange(of: eventStore.asking != nil) { _, asking in
            guard asking, let question = eventStore.asking else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            popups.ask(question.popup)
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
