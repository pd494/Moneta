import Moneta
import SwiftUI

struct HeaderButtons: View {
    let search: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            SearchButton(action: search)
            ProfileMenu()
        }
        .hotReload()
    }
}

private struct ProfileMenu: View {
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
            Image(systemName: "person.fill").headerIcon(.violet, fill: 0.14)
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

private struct SearchButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "magnifyingglass").headerIcon(.cardInk, fill: 0.06)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Search")
        .hotReload()
    }
}

@MainActor private extension Image {
    func headerIcon(_ color: Color, fill: Double) -> some View {
        self
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 34, height: 34)
            .background(color.opacity(fill), in: .circle)
            .padding(5)
            .contentShape(.circle)
    }
}
