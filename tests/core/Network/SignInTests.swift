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

@Test func aSignInCallbackWithAnErrorThrowsAndStaysSignedOut() async throws {
    let backend = backend(temporaryPath())
    var start: URL?
    await #expect { try await backend.signIn(returnURL: "moneta://auth") { start = $0; return URL(string: "moneta://auth?error=server_error")! } } throws: {
        ($0 as? HTTPError)?.message == "sign-in failed: server_error"
    }
    await #expect(throws: CancellationError.self) { try await backend.signIn(returnURL: "moneta://auth") { _ in URL(string: "moneta://auth?error=access_denied")! } }
    #expect(Backend.queryItems(of: try #require(start))["return"] == "moneta://auth")
    #expect(start?.path() == "/v1/oauth/google/start")
    await #expect(throws: CancellationError.self) {
        try await backend.signIn(with: .microsoft, returnURL: "moneta://auth") { start = $0; return URL(string: "moneta://auth?error=access_denied")! }
    }
    #expect(start?.path() == "/v1/oauth/microsoft/start")
    #expect(await backend.session == nil)
}

@Test func aLinkCallbackCarriesTheAccountAndItsCode() throws {
    let linked = try Backend.linked(from: URL(string: "moneta://auth?account=a1&code=c1")!)
    #expect(linked == ("a1", "c1"))
    #expect(throws: CancellationError.self) { try Backend.linked(from: URL(string: "moneta://auth?error=access_denied")!) }
    #expect { try Backend.linked(from: URL(string: "moneta://auth?error=no_refresh_token")!) } throws: { ($0 as? HTTPError)?.reason == "no_refresh_token" }
    #expect { try Backend.linked(from: URL(string: "moneta://auth?account=a1")!) } throws: { ($0 as? HTTPError)?.message == "link failed: no account returned" }
}

@Test func anUnknownAccountStatusStillReads() throws {
    let account = try JSONDecoder().decode(Account.self, from: Data(#"{"id":"a1","kind":"zoom","email":"a@example.com","status":"paused"}"#.utf8))
    #expect(account.status == .active)
}

@Test func accountsOfAnUnknownKindAreLeftOut() throws {
    let json = #"[{"id":"g","kind":"github","email":"me","status":"active"},{"id":"z","kind":"zoom","email":"a@example.com","status":"active"}]"#
    #expect(try JSONDecoder().decode(KnownAccounts.self, from: Data(json.utf8)).accounts.map(\.id) == ["z"])
}

@Test func theWatcherSeesTheSignedInStateAndANewWatcherReplacesIt() async throws {
    let backend = backend(temporaryPath())
    var first = await backend.signedInChanges().makeAsyncIterator()
    #expect(await first.next() == false)
    try await backend.store("mt_new")
    #expect(await first.next() == true)
    var second = await backend.signedInChanges().makeAsyncIterator()
    #expect(await first.next() == nil)
    #expect(await second.next() == true)
    try await backend.store(nil)
    #expect(await second.next() == false)
}

@Test func aSessionUnreadableAtLaunchIsReadAgainAndNeverReportedAsSignedOut() async throws {
    let file = temporaryPath()
    try FileManager.default.createDirectory(atPath: file, withIntermediateDirectories: false)
    let backend = backend(file)
    #expect(await backend.session == nil)
    var changes = await backend.signedInChanges().makeAsyncIterator()
    try FileManager.default.removeItem(atPath: file)
    try Data("mt_later".utf8).write(to: URL(filePath: file))
    defer { try? FileManager.default.removeItem(atPath: file) }
    _ = try await backend.socketRequest()
    #expect(await backend.session == "mt_later")
    #expect(await changes.next() == true)
}

@Test func aSessionReadableByTheTimeTheWatcherStartsIsReportedSignedIn() async throws {
    let file = temporaryPath()
    try FileManager.default.createDirectory(atPath: file, withIntermediateDirectories: false)
    let backend = backend(file)
    try FileManager.default.removeItem(atPath: file)
    try Data("mt_later".utf8).write(to: URL(filePath: file))
    defer { try? FileManager.default.removeItem(atPath: file) }
    var changes = await backend.signedInChanges().makeAsyncIterator()
    #expect(await changes.next() == true)
}

@Test func aStaleBearerDoesNotEndTheNewSession() async throws {
    let backend = backend(temporaryPath())
    try await backend.store("mt_new")
    try await backend.endSession("mt_old")
    #expect(await backend.session == "mt_new")
    try await backend.endSession("mt_new")
    #expect(await backend.session == nil)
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

@Suite(.serialized) struct StubbedServerTests {
    @Test func aTokenMintedAcrossASignOutIsNotCachedForTheNextUser() async throws {
        let file = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: file)
        try await backend.store("mt_old")
        StubbedServer.reply = { request in
            let bearer = String(request.value(forHTTPHeaderField: "Authorization")!.dropFirst("Bearer ".count))
            if request.url!.path() == "/v1/me" { return (200, #"{"accounts":[{"id":"a1","kind":"google","email":"a@b.c","status":"active"}]}"#) }
            if bearer == "mt_old" { try await backend.store("mt_new") }
            return (200, #"{"accessToken":"token-for-\#(bearer)","expiresAt":32503680000000}"#)
        }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        #expect(try await backend.accessToken(for: .google) == "token-for-mt_old")
        _ = try await backend.accounts()
        #expect(try await backend.accessToken(for: .google) == "token-for-mt_new")
    }

    @Test func appleSignInTradesTheCodeAndOpensASession() async throws {
        let file = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: file)
        StubbedServer.reply = { request in
            switch request.url?.path() {
            case "/v1/apple/code": (200, #"{"code":"one-time"}"#)
            case "/v1/session": (200, #"{"session":"mt_apple"}"#)
            default: (404, "")
            }
        }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        try await backend.signIn(withAppleCode: "apple-code", verifier: Backend.makeVerifier())
        #expect(await backend.session == "mt_apple")
    }

    @Test func theServerSaysWhichSignInsWorkAndUnknownOnesAreLeftOut() async throws {
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: temporaryPath())
        StubbedServer.reply = { request in
            request.url?.path() == "/v1/sign-in" ? (200, #"{"kinds":["google","apple","later"]}"#) : (404, "")
        }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        #expect(try await backend.signInKinds() == [.google, .apple])
    }

    @Test func appleSignInWithoutAKeyOnTheServerIsUnavailable() async throws {
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: temporaryPath())
        StubbedServer.reply = { _ in (503, #"{"error":"sign-in with Apple is not set up","reason":"unavailable"}"#) }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        await #expect { try await backend.signIn(withAppleCode: "apple-code", verifier: Backend.makeVerifier()) } throws: { Backend.unavailable($0) }
        #expect(await backend.session == nil)
    }

    @Test(arguments: [(204, true), (401, false)]) func deletingTheAccountEndsTheSession(status: Int, deleted: Bool) async throws {
        let file = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: file)
        try await backend.store("mt_deleted")
        StubbedServer.reply = { request in
            let isDeletion = request.httpMethod == "DELETE" && request.url?.path() == "/v1/me"
            return (isDeletion && request.value(forHTTPHeaderField: "Authorization") == "Bearer mt_deleted" ? status : 404, "")
        }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        let done: Void? = try? await backend.deleteAccount()
        #expect((done != nil) == deleted)
        #expect(await backend.session == nil)
        #expect(!FileManager.default.fileExists(atPath: file))
    }

    @Test func signingOutOfflineEndsTheSessionNowAndOnTheServerLater() async throws {
        let file = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: file)
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        StubbedServer.reply = { _ in (404, "") }
        for token in ["mt_a.1", "mt_b.1"] {
            try await backend.store(token)
            try await backend.signOut()
            await backend.finishSignOuts()
        }
        #expect(await backend.session == nil)
        #expect(!FileManager.default.fileExists(atPath: file))
        #expect(try String(contentsOfFile: file + ".ended", encoding: .utf8) == "mt_a.1\nmt_b.1")
        StubbedServer.reply = { request in
            guard request.httpMethod == "DELETE", request.url?.path() == "/v1/session" else { return (404, "") }
            return (request.value(forHTTPHeaderField: "Authorization") == "Bearer mt_a.1" ? 204 : 401, "")
        }
        await backend.finishSignOuts()
        #expect(!FileManager.default.fileExists(atPath: file + ".ended"))
    }

    @Test(arguments: [404, 500]) func aDeletionTheServerRefusedKeepsTheSession(status: Int) async throws {
        let file = temporaryPath()
        defer { try? FileManager.default.removeItem(atPath: file) }
        let backend = Backend(url: URL(string: "https://\(StubbedServer.host)")!, sessionFile: file)
        try await backend.store("mt_kept")
        StubbedServer.reply = { _ in (status, "") }
        URLProtocol.registerClass(StubbedServer.self)
        defer { URLProtocol.unregisterClass(StubbedServer.self) }
        await #expect { try await backend.deleteAccount() } throws: { ($0 as? HTTPError)?.status == status }
        #expect(await backend.session == "mt_kept")
    }
}

private final class StubbedServer: URLProtocol {
    static let host = "stubbed.moneta.example.com"
    nonisolated(unsafe) static var reply: @Sendable (URLRequest) async throws -> (status: Int, body: String) = { _ in (200, "") }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        nonisolated(unsafe) let loading = self
        Task { await loading.respond() }
    }

    private func respond() async {
        let (status, body) = (try? await Self.reply(request)) ?? (200, "")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func backend(_ sessionFile: String) -> Backend {
    Backend(url: URL(string: "https://moneta.example.com")!, sessionFile: sessionFile)
}

private func temporaryPath() -> String {
    FileManager.default.temporaryDirectory.appending(path: "moneta-test-\(UUID().uuidString)").path
}

@Test func theAddressOfTheBookingPageHoldsNoPartOfTheSession() async throws {
    let backend = Backend(url: URL(string: "https://moneta.test")!, sessionFile: "/tmp/\(UUID())")
    let page = BookingPage(host: "Sam")
    #expect(await backend.address(of: page) == nil)
    try await backend.store("mt_abc.private")
    #expect(await backend.address(of: page)?.absoluteString == "https://moneta.test/book/abc.\(page.secret)")
    #expect(page.secret.count == 43)
}
