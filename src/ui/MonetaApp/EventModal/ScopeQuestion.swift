import SwiftUI

extension View {
    func scopeQuestion() -> some View {
        let (title, role): (String, ButtonRole?) = switch eventStore.asking?.action {
        case .delete: ("Delete a repeating event", .destructive)
        case .respond: ("Answer a repeating event", nil)
        case .edit, nil: ("Change a repeating event", nil)
        }
        return alert(
            title,
            isPresented: Binding { eventStore.asking != nil } set: { if !$0 { eventStore.answer(nil) } }
        ) {
            let scopes = eventStore.asking?.scopes ?? []
            if scopes.contains(.this) {
                Button("This event", role: role) { eventStore.answer(.this) }
            }
            if scopes.contains(.following) {
                Button("This and following events", role: role) { eventStore.answer(.following) }
            }
            if scopes.contains(.all) {
                Button("All events", role: role) { eventStore.answer(.all) }
            }
            Button("Cancel", role: .cancel) { eventStore.answer(nil) }
        }
        .alert("Email the guests?", isPresented: Binding { eventStore.mailing != nil } set: { if !$0 { eventStore.mailing = nil } }, presenting: eventStore.mailing) { write in
            Button("Save and email") { eventStore.saveAndMail(write) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Outlook always emails guests about this change. Nothing is saved yet.")
        }
    }
}
