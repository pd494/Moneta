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

    private(set) var accounts: [Account] = []
    private(set) var linking: AccountKind?
    @ObservationIgnored private var session = 0

    func account(_ kind: AccountKind) -> Account? { accounts.first { $0.kind == kind } }

    func load() async {
        guard EventStore.fixture == nil else { return }
        let started = session
        do {
            let loaded = try await moneta.backend.accounts()
            if session == started { accounts = loaded }
        } catch {
            Self.log.error("Loading accounts failed: \(error.localizedDescription)")
        }
    }

    func link(_ kind: AccountKind, with browser: WebAuthenticationSession) async {
        guard linking == nil else { return }
        linking = kind
        defer { linking = nil }
        let started = session
        do {
            let linked = try await moneta.backend.link(kind, returnURL: "moneta://auth") { start in
                try await browser.authenticate(using: start, callback: .customScheme("moneta"), additionalHeaderFields: [:])
            }
            guard session == started else { return }
            accounts = accounts.filter { $0.id != linked.id } + [linked]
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
            try await moneta.backend.unlink(account.id)
            if session == started { accounts.removeAll { $0.id == account.id } }
        } catch {
            Self.log.error("Unlinking \(account.kind.rawValue) failed: \(error.localizedDescription)")
            guard session == started else { return }
            eventStore.failure = "Couldn't disconnect \(account.kind.name)."
        }
    }

    func clear() {
        session += 1
        accounts = []
    }
}
