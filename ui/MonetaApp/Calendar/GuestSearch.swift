import Moneta
import SwiftUI

struct GuestSearch: View {
    private static let limit = 6

    @Binding var guests: [EventForm.Guest]
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    @State private var query = ""
    @State private var people: [EventForm.Guest] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InlineField(text: $query, prompt: "Name or email", accent: accent, focus: focus, field: .guests)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.return)
                .onSubmit(submit)
            if guests.isEmpty && matches.isEmpty && invite == nil {
                Text("Type an email to invite someone new.")
                    .font(.allo(13, weight: 500))
                    .foregroundStyle(Color.soft)
            } else {
                Flow(spacing: 7) {
                    ForEach(guests, id: \.email) { guest in
                        Chip(guest.name, on: true, accent: accent) { guests.removeAll { $0.email == guest.email } }
                    }
                    if let invite {
                        Chip("Invite \(invite)", accent: accent) { add(EventForm.Guest(email: invite, name: invite)) }
                    }
                    ForEach(matches, id: \.email) { guest in
                        Chip(guest.name, accent: accent) { add(guest) }
                    }
                }
            }
        }
        .onAppear { people = Self.known() }
        .hotReload()
    }

    private var typed: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private var invite: String? {
        typed.contains("@") && !people.contains { $0.email == typed } && !guests.contains { $0.email == typed } ? typed : nil
    }

    private var matches: [EventForm.Guest] {
        let taken = Set(guests.map(\.email))
        return Array(people.filter { !taken.contains($0.email) && (typed.isEmpty || $0.name.lowercased().contains(typed) || $0.email.contains(typed)) }.prefix(Self.limit))
    }

    private func submit() {
        if typed.contains("@"), !guests.contains(where: { $0.email == typed }) {
            add(people.first { $0.email == typed } ?? EventForm.Guest(email: typed, name: typed))
        }
        focus.wrappedValue = .guests
    }

    private func add(_ guest: EventForm.Guest) {
        guests.append(guest)
        query = ""
        focus.wrappedValue = .guests
    }

    private static func known() -> [EventForm.Guest] {
        let mine = Set(eventStore.loaded.calendars.map { $0.id.lowercased() })
        var seen: [String: (guest: EventForm.Guest, count: Int)] = [:]
        for event in eventStore.loaded.events {
            for attendee in event.attendees ?? [] where !mine.contains(attendee.email.lowercased()) {
                let email = attendee.email.lowercased()
                let name = attendee.displayName ?? seen[email]?.guest.name ?? attendee.email
                seen[email] = (EventForm.Guest(email: email, name: name), (seen[email]?.count ?? 0) + 1)
            }
        }
        return seen.values.sorted { $0.count > $1.count }.map(\.guest)
    }
}
