import CryptoKit
import Foundation
import os

private let log = Logger(subsystem: "app.moneta", category: "session")

public enum AccountKind: String, Codable, Sendable {
    case google, microsoft, zoom, apple

    public static let withCalendars = [google, microsoft]
    public var hasCalendars: Bool { Self.withCalendars.contains(self) }
}

public struct Account: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case active, needsReauth

        public init(from decoder: any Decoder) throws {
            self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .active
        }
    }

    public let id: String
    public let kind: AccountKind
    public let email: String
    public let status: Status
}

public struct KnownAccounts: Decodable {
    private struct Entry: Decodable {
        let account: Account?

        private enum Key: String, CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            let kind = try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .kind)
            account = AccountKind(rawValue: kind) == nil ? nil : try Account(from: decoder)
        }
    }

    public let accounts: [Account]

    public init(from decoder: any Decoder) throws {
        accounts = try decoder.singleValueContainer().decode([Entry].self).compactMap(\.account)
    }
}

private struct Me: Decodable {
    private static let applePrefix = "apple:"

    let identity: String?
    let accounts: KnownAccounts

    var appleUser: String? {
        guard let identity, identity.hasPrefix(Self.applePrefix) else { return nil }
        return String(identity.dropFirst(Self.applePrefix.count))
    }
}

public struct AgentApp: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String
}

private struct AgentApps: Decodable {
    let agents: [AgentApp]
}

private struct Ticket: Decodable {
    let url: URL
}

private struct SignInKinds: Decodable {
    let kinds: [String]
}

private struct SignInCode: Decodable {
    let code: String
}

private struct Session: Decodable {
    let session: String
}

private struct Minted: Decodable {
    let accessToken: String
    let expiresAt: Double
}

private let verifierByteCount = 32
private let callbackTimeout: TimeInterval = 300
private let pollSliceMilliseconds: Int32 = 250
private let requestReadSeconds = 5
private let requestBufferSize = 16384
private let listenBacklog: Int32 = 4

public actor Backend {
    static let missingAccount = "missingAccount"
    static let signedOut = HTTPError(401, "signed out: sign in again")

    let url: URL
    private let stored: SessionStore
    private let ended: SessionStore
    private let database: LocalDatabase?
    private(set) var session: String?
    private var forgetsLateChanges = false
    private var unreadableSession: (any Error)?
    private var linked: [Account]?
    public private(set) var appleUser: String?
    private var asked = 0
    private var answered = 0
    private var tokens: [String: (value: String, expires: Date)] = [:]
    private var signedInWatcher: AsyncStream<Bool>.Continuation?
    public nonisolated let launchedSignedIn: Bool

    package init(url: URL, sessionFile: String?, database: LocalDatabase? = nil) {
        self.url = url
        self.database = database
        stored = SessionStore(file: sessionFile, name: "session")
        ended = SessionStore(file: sessionFile, name: "ended")
        do {
            let token = try stored.read()
            if let token { try database?.open(for: Self.person(of: token), launching: true) }
            session = token
        } catch {
            unreadableSession = error
        }
        launchedSignedIn = session != nil
    }

    public func signedInChanges() -> AsyncStream<Bool> {
        readAgainIfUnreadable()
        signedInWatcher?.finish()
        let (changes, watcher) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        signedInWatcher = watcher
        if unreadableSession == nil { watcher.yield(session != nil) }
        return changes
    }

    public var signedOut: Bool { session == nil && unreadableSession == nil }

    public func registerDevice(_ token: Data, sandbox: Bool, bundleID: String) async throws {
        _ = try await request("POST", "v1/devices", body: .object(Self.receiver(token, sandbox, bundleID)), as: JSON?.self)
    }

    public func endLiveActivity(_ id: String, at end: Date, token: Data, sandbox: Bool, bundleID: String) async throws {
        var body = Self.receiver(token, sandbox, bundleID)
        body["id"] = .string(id)
        body["endsAt"] = .number((end.timeIntervalSince1970 * 1000).rounded())
        _ = try await request("POST", "v1/live", body: .object(body), as: JSON?.self)
    }

    private static func receiver(_ token: Data, _ sandbox: Bool, _ bundleID: String) -> [String: JSON] {
        ["token": .string(token.map { String(format: "%02x", $0) }.joined()), "environment": .string(sandbox ? "sandbox" : "production"), "bundleId": .string(bundleID)]
    }

    public func accounts() async throws -> [Account] {
        let sent = try bearer()
        asked += 1
        let turn = asked
        let me = try await request("GET", "v1/me", as: Me.self)
        let accounts = me.accounts.accounts
        guard session == sent else { return accounts }
        guard turn > answered else { return linked ?? accounts }
        answered = turn
        linked = accounts
        appleUser = me.appleUser
        return accounts
    }

    package func signIn(open: @escaping @Sendable (URL) -> Void) async throws -> [Account] {
        try await loopback(open: open) { returnURL, browse in try await signIn(returnURL: returnURL, browse: browse) }
        return try await accounts()
    }

    public nonisolated func signIn(with kind: AccountKind = .google, returnURL: String, browse: (URL) async throws -> URL) async throws {
        let verifier = Self.makeVerifier()
        let start = url.appending(path: "v1/oauth/\(kind.rawValue)/start").appending(queryItems: [
            URLQueryItem(name: "intent", value: "signin"),
            URLQueryItem(name: "return", value: returnURL),
            URLQueryItem(name: "challenge", value: Self.challenge(for: verifier)),
        ])
        let reply = Self.queryItems(of: try await browse(start))
        if reply["error"] == "access_denied" { throw CancellationError() }
        guard let code = reply["code"] else { throw HTTPError(400, "sign-in failed: \(reply["error"] ?? "no code returned")", reason: reply["error"]) }
        try await openSession(code: code, verifier: verifier)
    }

    public nonisolated func signInKinds() async throws -> [AccountKind] {
        try await send("GET", url.appending(path: "v1/sign-in"), bearer: nil, as: SignInKinds.self).kinds.compactMap(AccountKind.init)
    }

    public nonisolated func signIn(withAppleCode appleCode: String, verifier: String) async throws {
        let body: JSON = ["code": .string(appleCode), "challenge": .string(Self.challenge(for: verifier))]
        let code = try await send("POST", url.appending(path: "v1/apple/code"), bearer: nil, body: body, as: SignInCode.self).code
        try await openSession(code: code, verifier: verifier)
    }

    private nonisolated func openSession(code: String, verifier: String) async throws {
        let body: JSON = ["code": .string(code), "verifier": .string(verifier)]
        let token = try await send("POST", url.appending(path: "v1/session"), bearer: nil, body: body, as: Session.self).session
        try await store(token)
    }

    public static func unavailable(_ error: any Error) -> Bool { (error as? HTTPError)?.reason == "unavailable" }

    package func link(_ kind: AccountKind, open: @escaping @Sendable (URL) -> Void) async throws -> Account {
        try await loopback(open: open) { returnURL, browse in try await link(kind, returnURL: returnURL, browse: browse) }
    }

    public nonisolated func link(_ kind: AccountKind, email: String? = nil, returnURL: String, browse: (URL) async throws -> URL) async throws -> Account {
        var body: [String: JSON] = ["return": .string(returnURL)]
        if let email { body["email"] = .string(email) }
        let ticket = try await request("POST", "v1/oauth/\(kind.rawValue)/link-ticket", body: .object(body), as: Ticket.self)
        let (id, code) = try Self.linked(from: try await browse(ticket.url))
        _ = try await request("POST", "v1/accounts/\(segment(id))/confirm", body: ["code": .string(code)], as: JSON?.self)
        guard let account = try await accounts().first(where: { $0.id == id }) else {
            throw HTTPError(404, "linked account \(id) is not in the account list")
        }
        return account
    }

    static func linked(from callback: URL) throws -> (account: String, code: String) {
        let reply = queryItems(of: callback)
        if reply["error"] == "access_denied" { throw CancellationError() }
        guard let id = reply["account"], let code = reply["code"] else {
            throw HTTPError(400, "link failed: \(reply["error"] ?? "no account returned")", reason: reply["error"])
        }
        return (id, code)
    }

    public func unlink(_ id: String) async throws {
        _ = try await request("DELETE", "v1/accounts/\(segment(id))", as: JSON?.self)
        tokens[id] = nil
        answered = asked
        linked?.removeAll { $0.id == id }
    }

    public func agentApps() async throws -> [AgentApp] {
        try await request("GET", "v1/agents", as: AgentApps.self).agents
    }

    public func disconnect(agentApp id: String) async throws {
        _ = try await request("DELETE", "v1/agents/\(segment(id))", as: JSON?.self)
    }

    public func signOut() throws {
        let token = try bearer()
        try forget()
        try ended.save((endedSessions() + [token]).joined(separator: "\n"))
        try store(nil)
    }

    public func signOutEverywhere() async throws {
        let sent = try bearer()
        do {
            _ = try await send("DELETE", url.appending(path: "v1/sessions"), bearer: sent, as: JSON?.self)
        } catch let error as HTTPError where error.status == 401 {}
        guard session == sent else { return }
        try store(nil)
        try forget()
    }

    public func finishSignOuts() async {
        do {
            if forgetsLateChanges, session == nil { try database?.clear() }
            forgetsLateChanges = false
            for token in try endedSessions() {
                do {
                    _ = try await send("DELETE", url.appending(path: "v1/session"), bearer: token, as: JSON?.self)
                } catch let error as HTTPError where error.status == 401 {}
                let left = try endedSessions().filter { $0 != token }
                try ended.save(left.isEmpty ? nil : left.joined(separator: "\n"))
            }
        } catch {
            log.info("Ending a session on the server waits: \(error.localizedDescription)")
        }
    }

    private func forget() throws {
        forgetsLateChanges = true
        try database?.clear()
    }

    private func endedSessions() throws -> [String] {
        try ended.read()?.split(separator: "\n").map(String.init) ?? []
    }

    static func person(of token: String) -> String { String(token.prefix { $0 != "." }) }

    public func deleteAccount() async throws {
        _ = try await request("DELETE", "v1/me", as: JSON?.self)
        try store(nil)
        try forget()
    }

    nonisolated func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type
    ) async throws -> T {
        let session = try await bearer()
        do {
            return try await send(method, url.appending(path: path), query: query, bearer: session, body: body, as: type)
        } catch let error as HTTPError where error.status == 401 {
            try await endSession(session)
            throw error
        }
    }

    func linkedCalendarAccounts() async throws -> [Account] {
        let known = if let linked { linked } else { try await accounts() }
        return known.filter(\.kind.hasCalendars)
    }

    func calendarAccounts() async throws -> [Account] {
        let calendars = try await linkedCalendarAccounts()
        if calendars.isEmpty { throw Self.missing("calendar") }
        return calendars
    }

    func calendarAccount(_ id: String?) async throws -> Account {
        let accounts = try await calendarAccounts()
        guard let id else {
            let active = accounts.filter { $0.status == .active }
            return active.first { $0.kind == .google } ?? active.first ?? accounts[0]
        }
        guard let account = accounts.first(where: { $0.id == id }) else { throw Self.missing("such calendar") }
        return account
    }

    private static func missing(_ kind: String) -> HTTPError {
        HTTPError(404, "no \(kind) account is linked", reason: missingAccount)
    }

    func accessToken(for kind: AccountKind, account id: String? = nil, replacing rejected: String? = nil) async throws -> String {
        func pick(from accounts: [Account]) -> Account? {
            if let id { return accounts.first { $0.id == id } }
            let matching = accounts.filter { $0.kind == kind }
            return matching.first { $0.status == .active } ?? matching.first
        }
        if let account = linked.flatMap(pick), let cached = tokens[account.id], cached.value != rejected, cached.expires > .now.addingTimeInterval(60) {
            return cached.value
        }
        let known = try await accounts()
        guard let account = pick(from: known) else { throw Self.missing(kind.rawValue) }
        let signsIn = kind.hasCalendars && known.count { $0.kind.hasCalendars } == 1 && !known.contains { $0.kind == .apple }
        let sent = try bearer()
        let minted: Minted
        do {
            minted = try await request("POST", "v1/accounts/\(account.id)/token", body: rejected.map { ["rejected": .string($0)] }, as: Minted.self)
        } catch let error as HTTPError where error.status == 409 && signsIn {
            _ = try? await send("DELETE", url.appending(path: "v1/session"), bearer: sent, as: JSON?.self)
            try endSession(sent)
            throw Self.signedOut
        }
        if session == sent, linked?.contains(where: { $0.id == account.id }) == true {
            tokens[account.id] = (minted.accessToken, Date(timeIntervalSince1970: minted.expiresAt / 1000))
        }
        return minted.accessToken
    }

    func socketRequest() throws -> URLRequest {
        let session = try bearer()
        let socket = url.appending(path: "v1/socket")
        try requireSecure(socket)
        var request = URLRequest(url: socket)
        request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
        return request
    }

    func store(_ token: String?) throws {
        if let token { try database?.open(for: Self.person(of: token), launching: false) }
        try stored.save(token)
        session = token
        unreadableSession = nil
        tokens = [:]
        linked = nil
        appleUser = nil
        signedInWatcher?.yield(token != nil)
    }

    func endSession(_ bearer: String) throws {
        if session == bearer { try store(nil) }
    }

    private func bearer() throws -> String {
        readAgainIfUnreadable()
        guard let session else { throw unreadableSession ?? Self.signedOut }
        return session
    }

    private func readAgainIfUnreadable() {
        guard session == nil, unreadableSession != nil else { return }
        do {
            let token = try stored.read()
            if let token { try database?.open(for: Self.person(of: token), launching: true) }
            session = token
            unreadableSession = nil
            if session != nil { signedInWatcher?.yield(true) }
        } catch {
            unreadableSession = error
        }
    }

    public static func makeVerifier() -> String {
        base64URL(SymmetricKey(size: SymmetricKeySize(bitCount: verifierByteCount * 8)).withUnsafeBytes { Data($0) })
    }

    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func loopback<T>(open: @escaping @Sendable (URL) -> Void, _ body: (String, (URL) async throws -> URL) async throws -> T) async throws -> T {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        let size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                var length = size
                return bind(listener, pointer, size) == 0 && listen(listener, listenBacklog) == 0 && getsockname(listener, pointer, &length) == 0
            }
        }
        guard listening else { throw HTTPError(500, "cannot listen on 127.0.0.1") }
        let path = "/" + UUID().uuidString
        return try await body("http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))\(path)") { start in
            open(start)
            return try await Self.awaitCallback(on: listener, path: path)
        }
    }

    static func queryItems(of url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }) { $1 }
    }

    @concurrent private static func awaitCallback(on listener: Int32, path: String) async throws -> URL {
        let deadline = Date.now.addingTimeInterval(callbackTimeout)
        while true {
            try Task.checkCancellation()
            guard Date.now < deadline else { throw HTTPError(408, "timed out waiting for the browser") }
            var watch = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            let ready = poll(&watch, 1, pollSliceMilliseconds)
            guard ready >= 0 else { throw HTTPError(500, "cannot wait for the browser: \(String(cString: strerror(errno)))") }
            if ready == 0 { continue }
            if let callback = answerCallback(accept(listener, nil, nil), path: path) { return callback }
        }
    }

    private static func answerCallback(_ client: Int32, path: String) -> URL? {
        defer { close(client) }
        var wait = timeval(tv_sec: requestReadSeconds, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: requestBufferSize)
        let count = recv(client, &buffer, buffer.count, 0)
        let line = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).prefix { !$0.isNewline }
        let target = line.split(separator: " ").dropFirst().first.flatMap { URLComponents(string: String($0)) }
        let items = target?.path == path ? target?.queryItems ?? [] : []
        let page = "HTTP/1.1 \(items.isEmpty ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n<!doctype html><title>Moneta</title><p>You can close this tab.</p>"
        _ = Darwin.send(client, page, page.utf8.count, 0)
        if items.isEmpty { return nil }
        return target?.url
    }
}
