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
        }
    }
}

@MainActor @Observable final class AccountStore {
    private static let log = Logger(subsystem: "app.moneta.ios", category: "accounts")

    private static let savedKey = "accounts"

    private(set) var accounts = fixture ?? saved {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(accounts), forKey: Self.savedKey) }
    }
    private(set) var linking: AccountKind?
    @ObservationIgnored private var session = 0

    private static var saved: [Account] {
        UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode([Account].self, from: $0) } ?? []
    }

    #if DEBUG
    private static let fixture = EventStore.fixture == nil ? nil : CardFixture.accounts
    #else
    private static let fixture: [Account]? = nil
    #endif

    var google: [Account] { accounts.filter { $0.kind == .google } }

    func removable(_ account: Account) -> Bool { account.id != google.first?.id }

    func account(_ kind: AccountKind) -> Account? { accounts.first { $0.kind == kind } }

    func load() async {
        guard EventStore.fixture == nil else { return }
        let started = session
        do {
            let loaded = try await moneta.backend.accounts()
            guard session == started else { return }
            let changed = !accounts.isEmpty && Set(loaded.map(\.id)) != Set(accounts.map(\.id))
            let removed = accounts.filter { old in !loaded.contains { $0.id == old.id } }
            accounts = loaded
            removed.filter { $0.kind != .google }.forEach(issueStore.forget)
            google.forEach(contactBook.load)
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
            let linked = try await moneta.backend.link(kind, email: email, returnURL: "moneta://auth") { start in
                try await browser.authenticate(using: start, callback: .customScheme("moneta"), additionalHeaderFields: [:])
            }
            guard session == started else { return }
            if let old = accounts.firstIndex(where: { $0.id == linked.id }) { accounts[old] = linked } else { accounts.append(linked) }
            if kind == .google {
                contactBook.load(linked)
                eventStore.accountsChanged()
            } else {
                Task { await issueStore.load(kind) }
            }
        } catch ASWebAuthenticationSessionError.canceledLogin, is CancellationError {
        } catch {
            Self.log.error("Linking \(kind.rawValue) failed: \(error.localizedDescription)")
            let known = accounts
            await load()
            guard session == started, accounts == known else { return }
            eventStore.failure = "Couldn't connect \(kind.name)."
        }
    }

    func unlink(_ account: Account) async {
        let started = session
        do {
            if EventStore.fixture == nil { try await moneta.backend.unlink(account.id) }
            guard session == started else { return }
            accounts.removeAll { $0.id == account.id }
            if account.kind == .google { eventStore.accountsChanged() } else { issueStore.forget(account) }
        } catch {
            Self.log.error("Unlinking \(account.kind.rawValue) failed: \(error.localizedDescription)")
            guard session == started else { return }
            eventStore.failure = "Couldn't remove \(account.kind.name)."
        }
    }

    func clear() {
        session += 1
        accounts = []
    }
}

extension Account {
    var guest: EventForm.Guest { EventForm.Guest(email: email, name: email) }
}
