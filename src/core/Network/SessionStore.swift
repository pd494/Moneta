import Foundation
import Security

struct SessionStore {
    let file: String?
    let name: String
    private let synced: Bool

    init(file: String?, name: String, synced: Bool = false) {
        self.file = file.map { name == "session" ? $0 : "\($0).\(name)" }
        self.name = name
        #if os(iOS)
        self.synced = synced
        #else
        self.synced = false
        #endif
    }

    func read() throws -> String? {
        guard let file else { return try readKeychain() }
        let text: String
        do {
            text = try String(contentsOfFile: file, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty { return nil }
        return token
    }

    func save(_ token: String?) throws {
        if let file {
            try save(token, to: file)
        } else {
            try writeKeychain(token)
        }
    }

    private var keychainItem: [String: Any] {
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "moneta", kSecAttrAccount as String: name]
        if synced { item[kSecAttrSynchronizable as String] = true }
        return item
    }

    private func readKeychain() throws -> String? {
        var result: CFTypeRef?
        let query = keychainItem.merging([kSecReturnData as String: true]) { $1 }
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw HTTPError(500, "keychain error \(status)") }
        return String(decoding: data, as: UTF8.self)
    }

    private func save(_ token: String?, to file: String) throws {
        do {
            try FileManager.default.removeItem(atPath: file)
        } catch CocoaError.fileNoSuchFile {}
        guard let token else { return }
        let bytes = Array(token.utf8)
        let descriptor = open(file, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw HTTPError(500, "cannot write the session to \(file)") }
        defer { close(descriptor) }
        guard write(descriptor, bytes, bytes.count) == bytes.count else { throw HTTPError(500, "cannot write the session to \(file)") }
    }

    private func writeKeychain(_ token: String?) throws {
        guard let token else {
            let deleted = SecItemDelete(keychainItem as CFDictionary)
            guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw HTTPError(500, "keychain error \(deleted)") }
            return
        }
        let access = synced ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let fields: [String: Any] = [kSecValueData as String: Data(token.utf8), kSecAttrAccessible as String: access]
        var status = SecItemUpdate(keychainItem as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(keychainItem.merging(fields) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw HTTPError(500, "keychain error \(status)") }
    }
}
