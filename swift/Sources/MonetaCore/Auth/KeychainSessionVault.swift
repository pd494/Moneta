import Foundation
import Security

public struct KeychainSessionVault: SessionVault {
    private let service: String

    public init(profile: String) {
        service = "app.moneta.session.\(profile)"
    }

    public func load() throws(MonetaError) -> SessionToken? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        switch status {
        case errSecSuccess: return (result as? Data).flatMap { SessionToken(String(decoding: $0, as: UTF8.self)) }
        case errSecItemNotFound: return nil
        default: throw failure(status)
        }
    }

    public func save(_ token: SessionToken) throws(MonetaError) {
        let value = [kSecValueData as String: Data(token.rawValue.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(status) }
    }

    public func clear() throws(MonetaError) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "session"]
    }

    private func failure(_ status: OSStatus) -> MonetaError {
        .storage(SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status).")
    }
}
