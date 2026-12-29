import AuthenticationServices
import Moneta
import SwiftUI
import os

@MainActor let accountStore = AccountStore()

extension AccountKind {
    var name: String {
        switch self {
        case .google: "Google"
        case .microsoft: "Outlook"
        case .github: "GitHub"
        case .linear: "Linear"
        case .zoom: "Zoom"
        case .apple: "Apple"
        }
    }
}

extension WebAuthenticationSession {
    static let returnURL = "moneta://auth"

    func moneta(_ start: URL) async throws -> URL {
        try await authenticate(using: start, callback: .customScheme("moneta"), additionalHeaderFields: [:])
    }
}

@MainActor @Observable final class AccountStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "accounts")

    private static let savedKey = "accounts"

    private(set) var accounts = fixture ?? saved {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.savedKey) }
    }
    private(set) var linking: AccountKind?
    var wantsCalendar = false
    @ObservationIgnored private var session = 0

    private static var saved: [Account] {
        UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    #if DEBUG
    private static let fixture = EventStore.fixture == nil ? nil : CardFixture.accounts
    #else
    private static let fixture: [Account]? = nil
    #endif

    var calendarAccounts: [Account] { accounts.filter(\.kind.hasCalendars) }

    var profile: Account? { calendarAccounts.first { contactBook.portraits[$0.id] != nil } ?? calendarAccounts.first }

    var makesZoomLinks: Bool { account(.zoom)?.status == .active }

    var needsCalendar: Bool { !accounts.isEmpty && calendarAccounts.isEmpty }

    var signsIn: Account? { account(.apple) ?? calendarAccounts.first }

    func removable(_ account: Account) -> Bool { account.id != signsIn?.id }

    func account(_ kind: AccountKind) -> Account? { accounts.first { $0.kind == kind } }

    func load() async {
        guard EventStore.fixture == nil else { return }
        let started = session
        accounts.forEach(contactBook.load)
        do {
            let loaded = try await moneta.backend.accounts()
            guard session == started else { return }
            let changed = !accounts.isEmpty && Set(loaded.map(\.id)) != Set(accounts.map(\.id))
            let removed = accounts.filter { old in !loaded.contains { $0.id == old.id } }
            accounts = loaded
            removed.filter { !$0.kind.hasCalendars }.forEach(issueStore.forget)
            accounts.forEach(contactBook.load)
            if changed { eventStore.accountsChanged() }
        } catch {
            Self.log.error("Loading accounts failed: \(error.localizedDescription)")
        }
    }

    func link(_ kind: AccountKind, email: String? = nil, with browser: WebAuthenticationSession) async {
        guard linking == nil else { return }
        linking = kind
        defer { linking = nil }
        let started = session
        do {
            let linked = try await moneta.backend.link(kind, email: email, returnURL: WebAuthenticationSession.returnURL) { start in
                try await browser.moneta(start)
            }
            guard session == started else { return }
            if let old = accounts.firstIndex(where: { $0.id == linked.id }) { accounts[old] = linked } else { accounts.append(linked) }
            contactBook.load(linked)
            if kind.hasCalendars { eventStore.accountsChanged() } else if IssueStore.providers.contains(kind) { Task { await issueStore.load(kind) } }
        } catch ASWebAuthenticationSessionError.canceledLogin, is CancellationError {
        } catch {
            Self.log.error("Linking \(kind.rawValue) failed: \(error.localizedDescription)")
            let known = accounts
            await load()
            guard session == started, accounts == known else { return }
            eventStore.failure = Backend.unavailable(error) ? "\(kind.name) isn't available yet." : "Couldn't connect \(kind.name)."
        }
    }

    func unlink(_ account: Account) async {
        let started = session
        do {
            if EventStore.fixture == nil { try await moneta.backend.unlink(account.id) }
            guard session == started else { return }
            accounts.removeAll { $0.id == account.id }
            contactBook.forget(account)
            if account.kind.hasCalendars { eventStore.accountsChanged() } else { issueStore.forget(account) }
        } catch {
            Self.log.error("Unlinking \(account.kind.rawValue) failed: \(error.localizedDescription)")
            guard session == started else { return }
            eventStore.failure = "Couldn't remove \(account.kind.name)."
        }
    }

    func clear() {
        session += 1
        accounts = []
        wantsCalendar = false
    }
}

extension Account {
    var guest: EventForm.Guest { EventForm.Guest(email: email, name: email) }
}
