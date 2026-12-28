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
    private static let face: CGFloat = 36

    let calendar: CalendarListEntry
    @State private var query = ""
    @State private var role = Role.reader
    @FocusState private var typing: Bool

    var body: some View {
        SettingPage(title: "Shared with") {
            VStack(alignment: .leading, spacing: 26) {
                if let people = calendarStore.people(on: calendar) {
                    SettingChoiceCard(footer: "No email is sent, so tell them yourself.") {
                        field
                        if !query.isEmpty { matches(people) }
                    }
                    if !people.isEmpty { SettingGroup(inset: 30 + Self.face) { ForEach(people, content: row) } }
                } else if calendarStore.unreachable.contains(calendar.id) {
                    SettingGroup { SettingAction(title: "Couldn't load this. Try again") { Task { await calendarStore.loadSharing(of: calendar) } } }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 88)
                }
            }
            .animation(.change, value: calendarStore.people(on: calendar)?.map(\.id))
        }
        .scrollDismissesKeyboard(.never)
        .onChange(of: typing) { _, typing in if typing { contactBook.load(asking: true) } }
        .hotReload()
    }

    private var field: some View {
        HStack(spacing: 8) {
            AddressField(symbol: "person.badge.plus", prompt: "Add someone by email", text: $query, typing: $typing, submit: submit).lineLimit(1)
            if !query.isEmpty {
                RoleMenu(role: role, choices: Role.shared, pick: { role = $0 }) {
                    HStack(spacing: 4) {
                        Text(role.title)
                        Image(systemName: "chevron.down").font(.symbol(10, weight: .bold))
                    }
                    .pill(Color.chipInk, fill: Color.chipFill)
                }
                .transition(.opacity)
            }
        }
        .animation(.fade, value: query.isEmpty)
    }

    private var typed: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    @ViewBuilder private func matches(_ people: [AclRule]) -> some View {
        let taken = Set((people.map(\.scope.value) + [calendarStore.me(on: calendar)]).map { $0?.lowercased() ?? "" })
        let known = GuestSearch.matches(typed, without: taken, limit: Self.limit)
        if EventForm.Guest.isEmail(typed), !taken.contains(typed), !known.contains(where: { $0.email == typed }) {
            OptionRow(title: "Add \(typed)") {
                Image(systemName: "plus.circle.fill").font(.symbol(20, weight: .regular)).foregroundStyle(Color.soft)
            } action: { add(typed) }
        }
        ForEach(known, id: \.email) { guest in
            OptionRow(title: guest.name, detail: guest.name == guest.email ? nil : guest.email) { Face(guest: guest, size: 24) } action: { add(guest.email) }
        }
    }

    private func row(_ rule: AclRule) -> some View {
        let open = rule.scope.type == .default || rule.scope.type == .domain
        return RoleMenu(role: rule.role, choices: open ? [.freeBusyReader, .reader] : Role.shared, remove: { change(rule, to: .none) }, pick: { change(rule, to: $0) }) {
            HStack(spacing: 14) {
                if open {
                    Image(systemName: "globe").font(.symbol(18, weight: .bold)).foregroundStyle(Color.soft).frame(width: Self.face, height: Self.face).background(Color.chipFill, in: .circle)
                } else {
                    Face(guest: rule.guest, size: Self.face)
                }
                SettingWords(title: rule.name, note: rule.role.title).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down").font(.symbol(10, weight: .bold)).foregroundStyle(Color.soft)
            }
            .settingRow()
            .contentShape(.rect)
        }
        .accessibilityLabel("Access for \(rule.name)")
        .accessibilityValue(rule.role.title)
    }

    private func change(_ rule: AclRule, to role: Role) {
        calendarStore.share(calendar, AclRule(rule.scope, role: role))
    }

    private func submit() {
        if EventForm.Guest.isEmail(typed), typed != calendarStore.me(on: calendar)?.lowercased() { add(typed) }
        Task { typing = true }
    }

    private func add(_ email: String) {
        query = ""
        calendarStore.share(calendar, AclRule(email: email, role: role))
    }
}

private struct RoleMenu<Label: View>: View {
    let role: Role
    let choices: [Role]
    var remove: (() -> Void)?
    let pick: (Role) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        PopupMenu(groups: { groups }) { label }.hotReload()
    }

    private var groups: [[PopupChoice]] {
        let roles = choices.map { choice in PopupChoice(title: choice.title, on: choice == role) { if choice != role { pick(choice) } } }
        guard let remove else { return [roles] }
        return [roles, [PopupChoice(title: "Remove", symbol: "trash", destructive: true, run: remove)]]
    }
}
