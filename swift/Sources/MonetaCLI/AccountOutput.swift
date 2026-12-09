import MonetaCore

extension Output {
    func accounts(_ accounts: [Account], heading: String? = nil) {
        if json { return emit(accounts.map(AccountJSON.init)) }
        if let heading { print(heading) }
        print(accounts.isEmpty ? "No accounts." : accounts.map(line).joined(separator: "\n"))
    }

    func session(_ accounts: [Account]?) {
        if json { return emit(SessionJSON(signedIn: accounts != nil, accounts: (accounts ?? []).map(AccountJSON.init))) }
        guard let accounts else { return print("Signed out.") }
        self.accounts(accounts, heading: "Signed in.")
    }

    private func line(_ account: Account) -> String {
        [account.id.description, account.kind.rawValue, account.email.description, account.status.rawValue].joined(separator: "  ")
    }
}

private struct AccountJSON: Encodable {
    let id: String
    let kind: String
    let email: String
    let status: String

    init(_ account: Account) {
        id = account.id.description
        kind = account.kind.rawValue
        email = account.email.description
        status = account.status.rawValue
    }
}

private struct SessionJSON: Encodable {
    let signedIn: Bool
    let accounts: [AccountJSON]
}
