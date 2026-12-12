import Foundation
import Testing

@testable import Moneta

@Test func challengeIsTheBase64URLSHA256OfTheVerifier() {
    #expect(challenge(for: "dBjftJeZ4CVP-mJ92BVjQV2_EC0uVt5MkqKfzO7Jpi0") == "GIcjGprfN-N30xN0tUhtmggxYpqwN8JagvqoszX63uY")
}

@Test func verifierIs32RandomBytesInBase64URL() {
    let first = makeVerifier()
    #expect(first.count == 43)
    #expect(first.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    #expect(first != makeVerifier())
}

@Test(.timeLimit(.minutes(1))) func signInSendsAChallengeAndStopsWhenCancelled() async throws {
    let moneta = Moneta(backend: URL(string: "https://moneta.example.com")!, sessionFile: temporaryPath())
    let (starts, sink) = AsyncStream.makeStream(of: URL.self)
    let signIn = Task { try await moneta.signIn { sink.yield($0) } }
    let start = try #require(await starts.first { _ in true })
    let items = URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems ?? []
    #expect(items.first { $0.name == "challenge" }?.value?.count == 43)
    signIn.cancel()
    await #expect(throws: CancellationError.self) { try await signIn.value }
}

@Test func aMissingOrEmptySessionFileIsSignedOut() throws {
    let file = temporaryPath()
    #expect(try Moneta.storedSession(file: file) == nil)
    try Data().write(to: URL(filePath: file))
    defer { try? FileManager.default.removeItem(atPath: file) }
    #expect(try Moneta.storedSession(file: file) == nil)
}

@Test func anUnreadableSessionFileThrows() throws {
    #expect(throws: (any Error).self) { try Moneta.storedSession(file: FileManager.default.temporaryDirectory.path) }
}

@Test func aFailedSignOutKeepsTheSession() async throws {
    let directory = temporaryPath()
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: false)
    let file = directory + "/session"
    try Data("mt_old".utf8).write(to: URL(filePath: file))
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
        try? FileManager.default.removeItem(atPath: directory)
    }
    let moneta = Moneta(backend: URL(string: "https://moneta.example.com")!, sessionFile: file)
    await #expect(throws: (any Error).self) { try await moneta.store(nil) }
    #expect(try await moneta.session.get() == "mt_old")
    #expect(FileManager.default.fileExists(atPath: file))
}

private func temporaryPath() -> String {
    FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
}
