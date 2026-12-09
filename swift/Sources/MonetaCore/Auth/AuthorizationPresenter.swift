import Foundation

public protocol AuthorizationPresenter: Sendable {
    func authorize(start: @escaping @Sendable (_ returnURL: URL) async throws -> URL) async throws -> URL
}

enum AuthorizationCallback: Equatable {
    case session(SessionToken)
    case account(AccountID)
    case failed(String)

    init?(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            self = .failed(error)
        } else if let raw = value("session") {
            guard let token = SessionToken(raw) else { self = .failed("malformed session"); return }
            self = .session(token)
        } else if let raw = value("account") {
            guard let id = AccountID(raw) else { self = .failed("malformed account"); return }
            self = .account(id)
        } else {
            return nil
        }
    }
}
