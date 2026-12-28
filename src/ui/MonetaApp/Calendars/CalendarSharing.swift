import Moneta
import SwiftUI

extension Role {
    static let shared: [Role] = [.freeBusyReader, .reader, .writer, .owner]

    var title: String {
        switch self {
        case .none: "No access"
        case .freeBusyReader: "See busy times"
        case .reader: "See details"
        case .writer: "Make changes"
        case .owner: "Manage sharing"
        }
    }
}

extension AclRule {
    @MainActor var name: String {
        switch scope.type {
        case .default: "Everyone"
        case .domain: "Everyone at \(scope.value ?? "")"
        case .user, .group: contactBook.name(of: guest)
        }
    }

    var guest: EventForm.Guest { EventForm.Guest(email: scope.value ?? "", name: scope.value ?? "") }
}

struct CalendarSharing: View {
    private static let limit = 4

    let calendar: CalendarListEntry
    @State private var query = ""
    @State private var role = Role.reader
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let people = calendarStore.people(on: calendar) {
                    field
                    if !query.isEmpty { matches(people) }
                    Caption("No email is sent, so tell them yourself.")
                    ForEach(people, content: row)
                } else if calendarStore.unreachable.contains(calendar.id) {
                    Button { Task { await calendarStore.loadSharing(of: calendar.id) } } label: {
                        Line(symbol: "arrow.clockwise") { RowText("Couldn't load this. Try again") }.contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 88)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.22), value: calendarStore.people(on: calendar)?.map(\.id))
        }
        .scrollDismissesKeyboard(.never)
        .calendarPage("Shared with")
        .onChange(of: typing) { _, typing in if typing { contactBook.load(asking: true) } }
        .hotReload()
    }

    private var field: some View {
        HStack(spacing: 8) {
            Line(symbol: "person.badge.plus", tint: typing ? Color.violet : .soft) {
                TextField("", text: $query, prompt: Text("Add someone by email").font(.row).foregroundStyle(Color.hint), axis: .vertical)
                    .font(.rowValue)
                    .foregroundStyle(Color.cardInk)
                    .tint(Color.violet)
                    .lineLimit(1)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.done)
                    .onReturn(in: $query) { _ in submit() }
                    .accessibilityLabel("Add someone by email")
            }
            if !query.isEmpty {
                RoleMenu(role: role, choices: Role.shared, pick: { role = $0 }).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: query.isEmpty)
    }

    private var typed: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    @ViewBuilder private func matches(_ people: [AclRule]) -> some View {
        let taken = Set((people.map(\.scope.value) + [calendarStore.me]).map { $0?.lowercased() ?? "" })
        let known = found(without: taken)
        if EventForm.Guest.isEmail(typed), !taken.contains(typed), !known.contains(where: { $0.email == typed }) {
            OptionRow(title: "Add \(typed)") {
                Image(systemName: "plus.circle.fill").font(.system(size: 20)).foregroundStyle(Color.soft)
            } action: { add(typed) }
        }
        ForEach(known, id: \.email) { guest in
            OptionRow(title: guest.name, detail: guest.name == guest.email ? nil : guest.email) { Face(guest: guest, size: 24) } action: { add(guest.email) }
        }
    }

    private func found(without taken: Set<String>) -> [EventForm.Guest] {
        var seen = taken
        let matching = (GuestSearch.known() + contactBook.people).filter {
            ($0.name.lowercased().contains(typed) || $0.email.contains(typed)) && seen.insert($0.email).inserted
        }
        return Array(matching.prefix(Self.limit))
    }

    private func row(_ rule: AclRule) -> some View {
        let open = rule.scope.type == .default || rule.scope.type == .domain
        return HStack(spacing: 10) {
            if open {
                Image(systemName: "globe").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.soft).frame(width: 28, height: 28)
            } else {
                Face(guest: rule.guest, size: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.name).font(.rowValue).foregroundStyle(Color.cardInk)
                if let email = rule.scope.value, !open, rule.name != email {
                    Text(email).font(.allo(13, weight: 400)).foregroundStyle(Color.muted)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            RoleMenu(role: rule.role, choices: open ? [.freeBusyReader, .reader] : Role.shared, remove: { change(rule, to: .none) }, pick: { change(rule, to: $0) })
                .accessibilityLabel("Access for \(rule.name)")
                .accessibilityValue(rule.role.title)
        }
        .padding(.leading, 3)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
    }

    private func change(_ rule: AclRule, to role: Role) {
        calendarStore.share(calendar, AclRule(rule.scope, role: role))
    }

    private func submit() {
        if EventForm.Guest.isEmail(typed), typed != calendarStore.me?.lowercased() { add(typed) }
        Task { typing = true }
    }

    private func add(_ email: String) {
        query = ""
        calendarStore.share(calendar, AclRule(email: email, role: role))
    }
}

private struct RoleMenu: View {
    let role: Role
    let choices: [Role]
    var remove: (() -> Void)?
    let pick: (Role) -> Void

    var body: some View {
        Menu {
            Picker("Access", selection: Binding { role } set: { if $0 != role { pick($0) } }) {
                ForEach(choices, id: \.self) { Text($0.title) }
            }
            if let remove {
                Button("Remove", systemImage: "trash", role: .destructive, action: remove)
            }
        } label: {
            HStack(spacing: 4) {
                Text(role.title)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .pill(Color.chipInk, fill: Color.chipFill)
        }
        .hotReload()
    }
}
