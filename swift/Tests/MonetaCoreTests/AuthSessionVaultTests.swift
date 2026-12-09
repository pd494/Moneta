import Foundation
@testable import MonetaCore
import Testing

struct AuthSessionVaultTests {
    static let token = StubBackend.token

    private func scratch() -> URL {
        URL.temporaryDirectory.appending(path: "moneta-vault-\(UUID().uuidString)")
    }

    private func permissions(_ file: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        return try #require(attributes[.posixPermissions] as? Int)
    }

    @Test
    func `the file vault round trips a session and clears it`() throws {
        let vault = FileSessionVault(file: scratch().appending(path: "session"))

        #expect(try vault.load() == nil)
        try vault.save(Self.token)
        #expect(try vault.load() == Self.token)
        try vault.clear()
        #expect(try vault.load() == nil)
        try vault.clear()
    }

    @Test
    func `the file vault writes the session readable by the owner only`() throws {
        let file = scratch().appending(path: "profile/session")
        try FileSessionVault(file: file).save(Self.token)

        #expect(try permissions(file) == 0o600)
    }

    @Test
    func `the file vault tightens permissions on an existing file`() throws {
        let directory = scratch()
        let file = directory.appending(path: "session")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))

        try FileSessionVault(file: file).save(Self.token)

        #expect(try permissions(file) == 0o600)
        #expect(try FileSessionVault(file: file).load() == Self.token)
    }

    @Test(arguments: ["", "mt_", "mt_a", "mt_.b", "mt_a.", "mt_a.b.c", "xx_a.b", "mt_a b.c"])
    func `a malformed session token is rejected`(raw: String) {
        #expect(SessionToken(raw) == nil)
    }

    @Test
    func `the Keychain vault round trips a session per profile`() throws {
        let profile = "test-\(UUID().uuidString)"
        let vault = KeychainSessionVault(profile: profile)
        defer { try? vault.clear() }

        #expect(try vault.load() == nil)
        try vault.save(Self.token)
        #expect(try vault.load() == Self.token)
        #expect(try KeychainSessionVault(profile: "other-\(profile)").load() == nil)
        try vault.clear()
        #expect(try vault.load() == nil)
    }
}
