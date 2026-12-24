import SwiftUI

extension View {
    func scopeQuestion() -> some View {
        let deleting = eventStore.asking?.edit == nil
        return alert(
            deleting ? "Delete a repeating event" : "Change a repeating event",
            isPresented: Binding { eventStore.asking != nil } set: { if !$0 { eventStore.answer(nil) } }
        ) {
            let role: ButtonRole? = deleting ? .destructive : nil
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
    }
}
