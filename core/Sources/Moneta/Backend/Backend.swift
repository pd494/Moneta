import CryptoKit
import Foundation
import Security

package enum AccountKind: String, Codable {
    case google, microsoft, github, linear
}

package struct Account: Codable {
    package let id: String
    package let kind: AccountKind
    package let email: String
    package let status: String
}

private struct Me: Decodable {
    let accounts: [Account]
}

private struct Ticket: Decodable {
    let url: URL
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

package actor Backend {
    static let signedOut = HTTPError(401, "signed out: run moneta auth login")

    let url: URL
    private let sessionFile: String?
    private(set) var session: String?
    private var unreadableSession: (any Error)?
    private var linked: [Account]?
    private var tokens: [String: (value: String, expires: Date)] = [:]

    package init(url: URL, sessionFile: String?) {
        self.url = url
        self.sessionFile = sessionFile
        do {
            session = try Self.storedSession(file: sessionFile)
        } catch {
            unreadableSession = error
        }
    }

    package func accounts() async throws -> [Account] {
        let accounts = try await request("GET", "v1/me", as: Me.self).accounts
        linked = accounts
        return accounts
    }

    package func signIn(open: @Sendable (URL) -> Void) async throws -> [Account] {
        let verifier = Self.makeVerifier()
        let reply = try await authorize(open: open) { returnURL in
            url.appending(path: "v1/oauth/google/start").appending(queryItems: [
                URLQueryItem(name: "intent", value: "signin"),
                URLQueryItem(name: "return", value: returnURL),
                URLQueryItem(name: "challenge", value: Self.challenge(for: verifier)),
            ])
        }
        guard let code = reply["code"] else { throw HTTPError(400, "sign-in failed: \(reply["error"] ?? "no code returned")") }
        let body: JSON = ["code": .string(code), "verifier": .string(verifier)]
        let token = try await send("POST", url.appending(path: "v1/session"), bearer: nil, body: body, as: Session.self).session
        let accounts = try await send("GET", url.appending(path: "v1/me"), bearer: token, as: Me.self).accounts
        try store(token)
        linked = accounts
        return accounts
    }

    package func link(_ kind: AccountKind, open: @Sendable (URL) -> Void) async throws -> Account {
        let reply = try await authorize(open: open) { returnURL in
            try await request("POST", "v1/oauth/\(kind.rawValue)/link-ticket", body: ["return": .string(returnURL)], as: Ticket.self).url
        }
        guard let id = reply["account"], let code = reply["code"] else { throw HTTPError(400, "link failed: \(reply["error"] ?? "no account returned")") }
        _ = try await request("POST", "v1/accounts/\(segment(id))/confirm", body: ["code": .string(code)], as: JSON?.self)
        guard let account = try await accounts().first(where: { $0.id == id }) else {
            throw HTTPError(404, "linked account \(id) is not in the account list")
        }
        return account
    }

    package func signOut(everywhere: Bool = false) async throws {
        do {
            _ = try await request("DELETE", everywhere ? "v1/sessions" : "v1/session", as: JSON?.self)
        } catch let error as HTTPError where error.status == 401 {}
        try store(nil)
    }

    nonisolated func request<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type
    ) async throws -> T {
        let session = try await bearer()
        return try await send(method, url.appending(path: path), query: query, bearer: session, body: body, as: type)
    }

    func accessToken(for kind: AccountKind) async throws -> String {
        if let account = linked?.first(where: { $0.kind == kind }), let cached = tokens[account.id], cached.expires > .now.addingTimeInterval(60) {
            return cached.value
        }
        guard let account = try await accounts().first(where: { $0.kind == kind }) else { throw HTTPError(404, "no \(kind.rawValue) account is linked") }
        let minted = try await request("POST", "v1/accounts/\(account.id)/token", as: Minted.self)
        tokens[account.id] = (minted.accessToken, Date(timeIntervalSince1970: minted.expiresAt / 1000))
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
        if let sessionFile {
            try writeSessionFile(sessionFile, token)
        } else {
            try writeKeychain(token)
        }
        session = token
        unreadableSession = nil
        tokens = [:]
        linked = nil
    }

    private func bearer() throws -> String {
        guard let session else { throw unreadableSession ?? Self.signedOut }
        return session
    }

    static func makeVerifier() -> String {
        base64URL(SymmetricKey(size: SymmetricKeySize(bitCount: verifierByteCount * 8)).withUnsafeBytes { Data($0) })
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static var keychainItem: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "moneta", kSecAttrAccount as String: "session"]
    }

    private static func storedSession(file: String?) throws -> String? {
        guard let file else { return keychainSession() }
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

    private static func keychainSession() -> String? {
        var result: CFTypeRef?
        let query = keychainItem.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func writeSessionFile(_ file: String, _ token: String?) throws {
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
        let deleted = SecItemDelete(Self.keychainItem as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw HTTPError(500, "keychain error \(deleted)") }
        guard let token else { return }
        let added = SecItemAdd(Self.keychainItem.merging([kSecValueData as String: Data(token.utf8)]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw HTTPError(500, "keychain error \(added)") }
    }

    private func authorize(open: @Sendable (URL) -> Void, start: (String) async throws -> URL) async throws -> [String: String] {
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
        open(try await start("http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))\(path)"))
        return try await Self.awaitCallback(on: listener, path: path)
    }

    @concurrent private static func awaitCallback(on listener: Int32, path: String) async throws -> [String: String] {
        let deadline = Date.now.addingTimeInterval(callbackTimeout)
        while true {
            try Task.checkCancellation()
            guard Date.now < deadline else { throw HTTPError(408, "timed out waiting for the browser") }
            var watch = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            let ready = poll(&watch, 1, pollSliceMilliseconds)
            guard ready >= 0 else { throw HTTPError(500, "cannot wait for the browser: \(String(cString: strerror(errno)))") }
            if ready == 0 { continue }
            if let items = answerCallback(accept(listener, nil, nil), path: path) { return items }
        }
    }

    private static func answerCallback(_ client: Int32, path: String) -> [String: String]? {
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
        return Dictionary(items.compactMap { item in item.value.map { (item.name, $0) } }) { $1 }
    }
}
