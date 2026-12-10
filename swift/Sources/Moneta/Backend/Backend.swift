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

private var keychainItem: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "moneta", kSecAttrAccount as String: "session"] }

extension Moneta {
    package func accounts() async throws -> [Account] {
        try await backendSend("GET", "v1/me", as: Me.self).accounts
    }

    package func signIn(open: @Sendable (URL) -> Void) async throws -> [Account] {
        let reply = try await authorize(open: open) { returnURL in
            var url = URLComponents(url: backend.appending(path: "v1/oauth/google/start"), resolvingAgainstBaseURL: false)!
            url.queryItems = [URLQueryItem(name: "intent", value: "signin"), URLQueryItem(name: "return", value: returnURL)]
            return url.url!
        }
        guard let code = reply["code"] else { throw HTTPError(400, "sign-in failed: \(reply["error"] ?? "no code returned")") }
        let token = try await send("POST", backend.appending(path: "v1/session"), bearer: nil, body: ["code": .string(code)], as: Session.self).session
        let accounts = try await send("GET", backend.appending(path: "v1/me"), bearer: token, as: Me.self).accounts
        try store(token)
        return accounts
    }

    package func link(_ kind: AccountKind, open: @Sendable (URL) -> Void) async throws -> Account {
        let reply = try await authorize(open: open) { returnURL in
            try await backendSend("POST", "v1/oauth/\(kind.rawValue)/link-ticket", body: ["return": .string(returnURL)], as: Ticket.self).url
        }
        guard let id = reply["account"], let code = reply["code"] else { throw HTTPError(400, "link failed: \(reply["error"] ?? "no account returned")") }
        _ = try await backendSend("POST", "v1/accounts/\(segment(id))/confirm", body: ["code": .string(code)], as: JSON?.self)
        guard let account = try await accounts().first(where: { $0.id == id }) else {
            throw HTTPError(404, "linked account \(id) is not in the account list")
        }
        return account
    }

    package func signOut(everywhere: Bool = false) async throws {
        do {
            _ = try await backendSend("DELETE", everywhere ? "v1/sessions" : "v1/session", as: JSON?.self)
        } catch let error as HTTPError where error.status == 401 {}
        try store(nil)
    }

    func backendSend<T: Decodable>(
        _ method: String, _ path: String, query: [String: String] = [:], body: JSON? = nil, as type: T.Type
    ) async throws -> T {
        guard let session else { throw HTTPError(401, "signed out: run moneta auth login") }
        return try await send(method, backend.appending(path: path), query: query, bearer: session, body: body, as: type)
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
                return bind(listener, pointer, size) == 0 && listen(listener, 4) == 0 && getsockname(listener, pointer, &length) == 0
            }
        }
        guard listener >= 0, listening else { throw HTTPError(500, "cannot listen on 127.0.0.1") }
        let path = "/" + UUID().uuidString
        open(try await start("http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))\(path)"))
        return try await awaitCallback(on: listener, path: path)
    }

    static func storedSession(file: String?) -> String? {
        if let file {
            return (try? String(contentsOfFile: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result: CFTypeRef?
        let query = keychainItem.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func store(_ token: String?) throws {
        session = token
        tokens = [:]
        if let file = sessionFile {
            try? FileManager.default.removeItem(atPath: file)
            guard let token else { return }
            let bytes = Array(token.utf8)
            let descriptor = open(file, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            defer { close(descriptor) }
            guard descriptor >= 0, write(descriptor, bytes, bytes.count) == bytes.count else { throw HTTPError(500, "cannot write the session to \(file)") }
            return
        }
        SecItemDelete(keychainItem as CFDictionary)
        guard let token else { return }
        let status = SecItemAdd(keychainItem.merging([kSecValueData as String: Data(token.utf8)]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw HTTPError(500, "keychain error \(status)") }
    }
}

@concurrent private func awaitCallback(on listener: Int32, path: String) async throws -> [String: String] {
    let deadline = Date.now.addingTimeInterval(300)
    while true {
        var watch = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&watch, 1, Int32(max(0, deadline.timeIntervalSinceNow * 1000))) > 0 else {
            throw HTTPError(408, "timed out waiting for the browser")
        }
        let client = accept(listener, nil, nil)
        defer { close(client) }
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var buffer = [UInt8](repeating: 0, count: 16384)
        let count = recv(client, &buffer, buffer.count, 0)
        let line = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).prefix { !$0.isNewline }
        let target = line.split(separator: " ").dropFirst().first.flatMap { URLComponents(string: String($0)) }
        let items = target?.path == path ? target?.queryItems ?? [] : []
        let status = items.isEmpty ? "404 Not Found" : "200 OK"
        let page = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n<!doctype html><title>Moneta</title><p>You can close this tab.</p>"
        _ = Darwin.send(client, page, page.utf8.count, 0)
        if items.isEmpty { continue }
        var reply: [String: String] = [:]
        for item in items { reply[item.name] = item.value }
        return reply
    }
}
