import Foundation
import Testing

@testable import Moneta

@Test func challengeIsTheBase64URLSHA256OfTheVerifier() {
    #expect(Backend.challenge(for: "dBjftJeZ4CVP-mJ92BVjQV2_EC0uVt5MkqKfzO7Jpi0") == "GIcjGprfN-N30xN0tUhtmggxYpqwN8JagvqoszX63uY")
}

@Test func verifierIs32RandomBytesInBase64URL() {
    let first = Backend.makeVerifier()
    #expect(first.count == 43)
    #expect(first.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    #expect(first != Backend.makeVerifier())
}

@Test(.timeLimit(.minutes(1))) func signInSendsAChallengeAndStopsWhenCancelled() async throws {
    let backend = backend(temporaryPath())
    let (starts, sink) = AsyncStream.makeStream(of: URL.self)
    let signIn = Task { try await backend.signIn { sink.yield($0) } }
    let start = try #require(await starts.first { _ in true })
    let items = URLComponents(url: start, resolvingAgainstBaseURL: false)?.queryItems ?? []
    #expect(items.first { $0.name == "challenge" }?.value?.count == 43)
    signIn.cancel()
    await #expect(throws: CancellationError.self) { try await signIn.value }
}

@Test func aMissingOrEmptySessionFileIsSignedOut() async throws {
    let file = temporaryPath()
    #expect(await backend(file).session == nil)
    try Data().write(to: URL(filePath: file))
    defer { try? FileManager.default.removeItem(atPath: file) }
    #expect(await backend(file).session == nil)
}

@Test func anUnreadableSessionFileFailsRequestsButNotLaunch() async throws {
    let backend = backend(FileManager.default.temporaryDirectory.path)
    #expect(await backend.session == nil)
    await #expect(throws: CocoaError.self) { try await backend.request("GET", "v1/me", as: JSON.self) }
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
    let backend = backend(file)
    await #expect(throws: (any Error).self) { try await backend.store(nil) }
    #expect(await backend.session == "mt_old")
    #expect(FileManager.default.fileExists(atPath: file))
}

private func backend(_ sessionFile: String) -> Backend {
    Backend(url: URL(string: "https://moneta.example.com")!, sessionFile: sessionFile)
}

private func temporaryPath() -> String {
    FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
}
