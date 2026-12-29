import Moneta
import SwiftUI

struct GuestSearch: View {
    private static let limit = 6
    private static let faces = 5
    private static let faceSize: CGFloat = 28
    private static let chevronRoom: CGFloat = 32

    @Binding var guests: [EventForm.Guest]
    @Binding var query: String
    let rights: Binding<EventForm.GuestRights>?
    let outlook: Bool
    let attendees: [Event.Attendee]
    let accent: Color
    let editable: Bool
    let expanded: Bool
    let room: CGFloat
    var focus: FocusState<EventEditor.Field?>.Binding
    let toggle: () -> Void
    @State private var position = ScrollPosition(edge: .top)
    @State private var moreBelow = false
    @Namespace private var circles
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let motion: Animation? = reduceMotion ? nil : .change
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if editable && (expanded || focus.wrappedValue == .guests) {
                    searchLine
                        .opacity(expanded ? 1 : 0.02)
                }
                if !(editable && expanded) { summaryLine }
            }
            .overlay(alignment: .topTrailing) {
                if !guests.isEmpty && !alone { chevron }
            }
            if listed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if editable { GuestMatches(typed: invite, known: matches, pick: add).padding(.leading, 36).transition(.opacity) }
                        ForEach(guests, id: \.email) { guest in
                            row(guest)
                                .padding(.leading, 42)
                                .padding(.trailing, 2)
                        }
                        if editable, !guests.isEmpty, let rights { GuestRightsRow(rights: rights, outlook: outlook).padding(.leading, 42).padding(.trailing, 2) }
                    }
                }
                .scrollPosition($position)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .tracksMoreBelow($moreBelow)
                .frame(maxHeight: room)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, -8)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) { faces.mask { Rectangle().padding(.top, listed ? 40 : 0) } }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [Color.card.opacity(0), Color.card], startPoint: .top, endPoint: .bottom)
                .frame(height: 36)
                .opacity(listed && moreBelow ? 1 : 0)
                .allowsHitTesting(false)
        }
        .clipped()
        .animation(motion, value: expanded)
        .animation(motion, value: guests)
        .animation(.fade, value: matches.map(\.email) + [invite ?? ""])
        .onChange(of: query) { if !query.isEmpty { position.scrollTo(edge: .top) } }
        .onChange(of: guests.count) { old, new in
            guard new > old else { return }
            Task { withAnimation(motion) { position.scrollTo(edge: .bottom) } }
        }
        .onChange(of: expanded, initial: true) { contactBook.load(asking: editable && expanded) }
        .hotReload()
    }

    private var alone: Bool { !editable && guests.count == 1 }
    private var listed: Bool { expanded && !alone }

    private var faces: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(guests.enumerated()), id: \.element.email) { index, guest in
                Face(guest: guest, size: Self.faceSize)
                    .overlay { Circle().strokeBorder(Color.card, lineWidth: listed || guests.count == 1 ? 0 : 1.5) }
                    .overlay(alignment: .bottomTrailing) { if listed || guests.count == 1 { mark(replies[guest.email]) } }
                    .opacity(listed || index < Self.faces ? 1 : 0)
                    .matchedGeometryEffect(id: guest.email, in: circles, properties: .position, isSource: false)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func slot(_ guest: EventForm.Guest) -> some View {
        Color.clear
            .frame(width: Self.faceSize, height: Self.faceSize)
            .matchedGeometryEffect(id: guest.email, in: circles)
    }

    private var searchLine: some View {
        Line(symbol: "person.2", tint: accent, tap: toggle) {
            InlineField(text: $query, prompt: guests.isEmpty ? "Add people" : "Add more", accent: accent, focus: focus, field: .guests, autofocus: guests.isEmpty || focus.wrappedValue != nil)
                .lineLimit(1)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .submitLabel(.return)
                .onReturn(in: $query) { _ in submit() }
                .padding(.trailing, guests.isEmpty ? 0 : Self.chevronRoom)
        }
        .transition(.opacity)
    }

    private var summaryLine: some View {
        Button(action: toggle) {
            Line(symbol: "person.2", tint: listed ? accent : .soft) {
                summary
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .padding(.trailing, guests.isEmpty ? 0 : Self.chevronRoom)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .allowsHitTesting(!alone)
        .accessibilityLabel(label)
        .transition(.opacity)
    }

    @ViewBuilder private var summary: some View {
        if guests.isEmpty {
            Text("Add people")
                .font(.row)
                .foregroundStyle(Color.muted)
        } else if listed {
            Text(label)
                .font(.rowValue)
                .foregroundStyle(Color.cardInk)
        } else if guests.count == 1 {
            HStack(spacing: 10) {
                slot(guests[0])
                Text(contactBook.name(of: guests[0]))
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .lineLimit(1)
                    .matchedGeometryEffect(id: "name \(guests[0].email)", in: circles, properties: .position, anchor: .leading)
            }
            .padding(.vertical, -2)
        } else {
            HStack(spacing: 8) {
                HStack(spacing: -8) { ForEach(guests.prefix(Self.faces), id: \.email, content: slot) }
                if guests.count > Self.faces {
                    Text("+\(guests.count - Self.faces)")
                        .font(.text(13, weight: 600, digits: true))
                        .foregroundStyle(Color.muted)
                }
            }
            .padding(.vertical, -2)
        }
    }

    private var label: String {
        switch guests.count {
        case 0: "Add people"
        case 1: "1 guest, \(contactBook.name(of: guests[0]))"
        default: "\(guests.count) guests"
        }
    }

    private var chevron: some View {
        Button(action: toggle) {
            Chevron(open: expanded, accent: accent)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .frame(width: 24, height: 24)
        .padding(.top, 12)
        .padding(.trailing, 6)
        .accessibilityLabel("Hide guests")
        .accessibilityHidden(!(expanded && editable))
    }

    private func row(_ guest: EventForm.Guest) -> some View {
        let name = contactBook.name(of: guest)
        let reply = replies[guest.email]
        return HStack(spacing: 8) {
            HStack(spacing: 10) {
                slot(guest)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.rowValue)
                        .foregroundStyle(Color.cardInk)
                        .matchedGeometryEffect(id: "name \(guest.email)", in: circles, properties: .position, anchor: .leading)
                        .lineLimit(1)
                    if let detail = detail(reply, optional: guest.optional) {
                        Text(detail)
                            .font(.text(13, weight: 400))
                            .foregroundStyle(Color.muted)
                            .lineLimit(1)
                    }
                    if let note = attendees.first(where: { $0.email.lowercased() == guest.email })?.comment, !note.isEmpty {
                        Text(note)
                            .font(.text(13, weight: 400))
                            .foregroundStyle(Color.cardInk)
                            .padding(.bottom, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            if editable {
                PopupMenu(groups: { [choices(guest)] }) {
                    Image(systemName: "ellipsis").font(.symbol(14, weight: .bold)).foregroundStyle(Color.soft).frame(width: 44, height: 44).contentShape(.rect)
                }
                .padding(.trailing, -10)
                .accessibilityLabel("Options for \(name)")
            }
        }
        .frame(minHeight: 44)
    }

    private func choices(_ guest: EventForm.Guest) -> [PopupChoice] {
        let presence = PopupChoice(title: guest.optional ? "Make required" : "Make optional", symbol: guest.optional ? "person.fill.checkmark" : "person.fill.questionmark") {
            if let index = guests.firstIndex(of: guest) { guests[index].optional.toggle() }
        }
        return [presence, PopupChoice(title: "Remove", symbol: "xmark", destructive: true) { guests.removeAll { $0.email == guest.email } }]
    }

    private func detail(_ reply: Event.Response?, optional: Bool) -> String? {
        let parts = [reply.map(words), optional ? "Optional" : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    @ViewBuilder private func mark(_ reply: Event.Response?) -> some View {
        if reply == .accepted || reply == .declined {
            Image(systemName: reply == .accepted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.symbol(11, weight: .bold))
                .foregroundStyle(Color.white, reply == .accepted ? Color.free : Color.busy)
                .padding(1)
                .background(Color.card, in: .circle)
                .offset(x: 3, y: 2)
        }
    }

    private func words(_ reply: Event.Response) -> String {
        switch reply {
        case .accepted: "Going"
        case .tentative: "Maybe"
        case .declined: "Declined"
        case .needsAction: "Waiting for reply"
        }
    }

    private var replies: [String: Event.Response] {
        Dictionary(attendees.map { ($0.email.lowercased(), $0.responseStatus ?? .needsAction) }) { first, _ in first }
    }

    private static var people: [EventForm.Guest] {
        var seen = Set<String>()
        return (known() + contactBook.people).filter { seen.insert($0.email).inserted }
    }

    private var typed: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private var invite: String? {
        EventForm.Guest.isEmail(typed) && !Self.people.contains { $0.email == typed } && !guests.contains { $0.email == typed } ? typed : nil
    }

    private var matches: [EventForm.Guest] { Self.matches(typed, without: Set(guests.map(\.email)), limit: Self.limit) }

    static func matches(_ typed: String, without taken: Set<String>, limit: Int) -> [EventForm.Guest] {
        guard !typed.isEmpty else { return [] }
        return Array(people.filter { !taken.contains($0.email) && ($0.name.lowercased().contains(typed) || $0.email.contains(typed)) }.prefix(limit))
    }

    private func submit() {
        if EventForm.Guest.isEmail(typed), !guests.contains(where: { $0.email == typed }) {
            add(Self.people.first { $0.email == typed } ?? EventForm.Guest(email: typed, name: typed))
        }
        Task { focus.wrappedValue = .guests }
    }

    private func add(_ guest: EventForm.Guest) {
        guests.append(guest)
        query = ""
        focus.wrappedValue = .guests
    }

    static func known() -> [EventForm.Guest] {
        let mine = Set(eventStore.loaded.calendars.map { $0.id.lowercased() })
        var seen: [String: (guest: EventForm.Guest, count: Int)] = [:]
        for event in eventStore.loaded.events {
            for attendee in event.attendees ?? [] where !mine.contains(attendee.email.lowercased()) {
                let email = attendee.email.lowercased()
                let name = attendee.displayName ?? seen[email]?.guest.name ?? attendee.email
                seen[email] = (EventForm.Guest(email: email, name: name), (seen[email]?.count ?? 0) + 1)
            }
        }
        return seen.values.sorted { ($1.count, $0.guest.email) < ($0.count, $1.guest.email) }.map(\.guest)
    }
}

private struct GuestRightsRow: View {
    @Binding var rights: EventForm.GuestRights
    let outlook: Bool

    var body: some View {
        PopupMenu(groups: { [choices] }) {
            HStack(spacing: 8) {
                Text(rights.text).font(.text(13, weight: 400)).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.symbol(11, weight: .bold)).foregroundStyle(Color.soft).frame(width: 24)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .hotReload()
    }

    private var choices: [PopupChoice] {
        let see = PopupChoice(title: "See who's coming", on: rights.seeOthers) { rights.seeOthers.toggle(); if !rights.seeOthers { rights.change = false } }
        guard !outlook else { return [see] }
        return [
            PopupChoice(title: "Change the event", on: rights.change) { rights = rights.change ? .init(change: false, invite: rights.invite, seeOthers: rights.seeOthers) : .init(change: true, invite: true, seeOthers: true) },
            PopupChoice(title: "Invite others", on: rights.invite) { rights.invite.toggle(); if !rights.invite { rights.change = false } },
            see,
        ]
    }
}

struct GuestMatches: View {
    let typed: String?
    let known: [EventForm.Guest]
    let pick: (EventForm.Guest) -> Void

    var body: some View {
        if let typed {
            OptionRow(title: "Add \(typed)") {
                Image(systemName: "plus.circle.fill").font(.symbol(20, weight: .regular)).foregroundStyle(Color.soft)
            } action: { pick(EventForm.Guest(email: typed, name: typed)) }
        }
        ForEach(known, id: \.email) { guest in
            OptionRow(title: guest.name, detail: guest.name == guest.email ? nil : guest.email) { Face(guest: guest, size: 24) } action: { pick(guest) }
        }
    }
}
