import Moneta
import SwiftUI

struct GuestSearch: View {
    private static let palette: [UInt32] = [0x7C6FE0, 0xE8AA25, 0x2E9D5B, 0xD9468A, 0x5496EE, 0xE07A2F, 0x42B780, 0x8F87EE]

    @Binding var guests: [EventForm.Guest]
    let limit: Int
    let filled: Bool
    var focus: FocusState<EventEditor.Field?>.Binding
    let done: () -> Void
    @State private var query = ""
    @State private var people: [EventForm.Guest] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: EventEditor.gap) {
                Image(systemName: "person.2")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.rowIcon)
                    .frame(width: EventEditor.column, height: 32)
                    .accessibilityHidden(true)
                Flow(spacing: 6) {
                    ForEach(Array(guests.enumerated()), id: \.element) { index, guest in
                        Self.tag(guest) { guests.remove(at: index) }
                    }
                    TextField("", text: $query, prompt: Text(guests.isEmpty ? "Name or email" : "Add more").foregroundStyle(Color.hint))
                        .font(.allo(15, weight: 500))
                        .foregroundStyle(Color.cardInk)
                        .tint(Color.violet)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.return)
                        .focused(focus, equals: .guests)
                        .onSubmit(submit)
                        .frame(minWidth: 110, minHeight: 32)
                }
                Button("Done", action: done)
                    .font(.allo(14.5, weight: 650))
                    .foregroundStyle(Color.violet)
                    .padding(.horizontal, 6)
                    .frame(height: 32)
            }
            .padding(.vertical, filled ? 6 : 4)
            .padding(.leading, filled ? 12 : 0)
            .padding(.trailing, filled ? 8 : 6)
            .background(filled ? Color.field : Color.violetRow, in: .rect(cornerRadius: filled ? 18 : 12, style: .continuous))
            suggestions
                .padding(.leading, filled ? 0 : EventEditor.column + EventEditor.gap)
                .padding(.top, filled ? 6 : 2)
                .padding(.bottom, 4)
        }
        .onAppear {
            focus.wrappedValue = .guests
            people = Self.known()
        }
        .sensoryFeedback(.selection, trigger: guests.count)
        .hotReload()
    }

    static func tags(_ guests: [EventForm.Guest], remove: @escaping (Int) -> Void) -> some View {
        Flow(spacing: 6) {
            ForEach(Array(guests.enumerated()), id: \.element) { index, guest in
                tag(guest) { remove(index) }
            }
        }
    }

    private static func tag(_ guest: EventForm.Guest, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            avatar(guest, size: 24)
            Text(guest.first).font(.allo(14, weight: 600)).foregroundStyle(Color.cardInk).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.soft).padding(4).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(guest.name)")
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .frame(height: 32)
        .background(.white, in: .capsule)
        .overlay { Capsule().strokeBorder(Color(0xE8E8EC), lineWidth: 1) }
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private static func avatar(_ guest: EventForm.Guest, size: CGFloat, color: Color? = nil) -> some View {
        Text(guest.name.first.map { String($0).uppercased() } ?? "?")
            .font(.allo(size * 0.45, weight: 700))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color ?? Color(palette[guest.email.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]), in: .circle)
    }

    private var matches: [EventForm.Guest] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let taken = Set(guests.map(\.email))
        return Array(people.filter { !taken.contains($0.email) && (typed.isEmpty || $0.name.lowercased().contains(typed) || $0.email.contains(typed)) }.prefix(limit))
    }

    @ViewBuilder private var suggestions: some View {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        let invite = typed.contains("@") && !people.contains { $0.email == typed } && !guests.contains { $0.email == typed }
        VStack(alignment: .leading, spacing: 0) {
            if invite {
                suggestion(EventForm.Guest(email: typed, name: typed), invite: true)
            }
            ForEach(matches, id: \.email) { suggestion($0, invite: false) }
            if !invite && matches.isEmpty {
                Text("Type an email to invite someone new.")
                    .font(.allo(12.5, weight: 500))
                    .foregroundStyle(Color.soft)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
            }
        }
    }

    private func suggestion(_ guest: EventForm.Guest, invite: Bool) -> some View {
        Button { add(guest) } label: {
            HStack(spacing: 12) {
                Self.avatar(guest, size: 32, color: invite ? Color.soft : nil)
                VStack(alignment: .leading, spacing: 1) {
                    Text(invite ? "Invite \(guest.email)" : guest.name).font(.allo(15.5, weight: 550)).foregroundStyle(Color.cardInk).lineLimit(1)
                    if !invite { Text(guest.email).font(.allo(12.5, weight: 500)).foregroundStyle(Color.soft).lineLimit(1) }
                }
                Spacer(minLength: 0)
                Text("+").font(.allo(20, weight: 600)).foregroundStyle(Color.violet)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private func submit() {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        if typed.contains("@") { add(people.first { $0.email == typed } ?? EventForm.Guest(email: typed, name: typed)) }
        focus.wrappedValue = .guests
    }

    private func add(_ guest: EventForm.Guest) {
        withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)) { guests.append(guest) }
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

private struct Flow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = place(subviews, width: width)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let last = index == subviews.count - 1
            var size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            if last { size.width = max(size.width, width - x) }
            size.width = min(size.width, width)
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
        }
        return frames
    }
}
