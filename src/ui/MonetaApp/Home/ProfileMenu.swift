import Moneta
import SwiftUI

struct ProfileMenu: View {
    @State private var signOutFailed = false
    @State private var signingOut = false

    var body: some View {
        Menu {
            if !eventStore.loaded.calendars.isEmpty {
                Menu("Calendars", systemImage: "calendar") {
                    ForEach(eventStore.loaded.calendars, id: \.id, content: calendarToggle)
                }
            }
            Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                signingOut = true
            }
        } label: {
            Image(systemName: "person.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.violet)
                .frame(width: 34, height: 34)
                .background(Color.violet.opacity(0.14), in: .circle)
                .padding(5)
                .contentShape(.circle)
        }
        .accessibilityLabel("Profile")
        .alert("Could not sign out. Try again.", isPresented: $signOutFailed) {}
        .alert("Sign out of Moneta?", isPresented: $signingOut) {
            Button("Sign out", role: .destructive) {
                Task { signOutFailed = (try? await moneta.backend.signOut()) == nil }
            }
            Button("Cancel", role: .cancel) {}
        }
        .hotReload()
    }

    private func calendarToggle(_ calendar: CalendarListEntry) -> some View {
        Toggle(isOn: Binding { eventStore.isShown(calendar) } set: { _ in eventStore.toggle(calendar) }) {
            Label {
                Text(EventStore.label(calendar))
            } icon: {
                Image(uiImage: UIImage(systemName: "circle.fill")!.withTintColor(UIColor(Tone(hex: calendar.backgroundColor).faint), renderingMode: .alwaysOriginal))
            }
        }
        .menuActionDismissBehavior(.disabled)
    }
}

struct SearchButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.cardInk)
                .frame(width: 34, height: 34)
                .background(Color.cardInk.opacity(0.06), in: .circle)
                .padding(5)
                .contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Search")
        .hotReload()
    }
}
