import Foundation
import Testing

@testable import Moneta

private let hookDeadline = Duration.seconds(120)
private let reuseMarginMilliseconds = 5.0 * 60 * 1000
private let refreshSlackMilliseconds = 15.0 * 1000
private let concurrentMints = 5
private let deviceTokenBytes = 32
private let monetaBundleID = "app.moneta.ios"
private let unknownAccount = String(repeating: "0", count: 32)
private let wrongSessionSecret = String(repeating: "A", count: 43)
private let primaryEvent = #"{"summary":"Moneta e2e hook","start":{"dateTime":"2027-03-03T09:00:00Z"},"end":{"dateTime":"2027-03-03T09:30:00Z"}}"#

private func accountID(_ kind: String, backend: URL, session: String) async throws -> String {
    let me = try await request("GET", backend.appending(path: "v1/me"), bearer: session).object
    let account = (me["accounts"] as? [Object] ?? []).first { $0["kind"] as? String == kind }
    return try #require(account?["id"] as? String)
}

@Suite(.enabled(if: hasSession), .serialized)
struct LiveBackendTests {
    let google: Google
    let account: String

    init() async throws {
        google = try await Google()
        account = try await accountID("google", backend: google.backend, session: google.session)
    }

    func send(_ method: String, _ path: String, _ body: Object? = nil) async throws -> (status: Int, object: Object) {
        let text = try body.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        return try await request(method, google.backend.appending(path: path), bearer: google.session, body: text)
    }

    func mintToken() async throws -> (accessToken: String, expiresAt: Double) {
        let minted = try await send("POST", "v1/accounts/\(account)/token")
        try #require(minted.status == 200, "mint answered \(minted.status)")
        return (try #require(minted.object["accessToken"] as? String), try #require(minted.object["expiresAt"] as? Double))
    }

    func googleAccepts(_ token: String) async throws -> Bool {
        let calendarList = URL(string: "https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=1")!
        return try await request("GET", calendarList, bearer: token).status == 200
    }

    func watchSelectedCalendars() async throws -> String {
        let calendars = try await google.moneta.calendars.list()
        let primary = try #require(calendars.first { $0.primary == true }?.id)
        let selected = calendars.filter { $0.selected == true }.map(\.id)
        let watched = try await send("POST", "v1/accounts/\(account)/watch", ["calendars": selected + [primary]])
        #expect(watched.status == 200)
        #expect((watched.object["calendars"] as? [String] ?? []).contains(primary))
        return primary
    }

    func withPrimaryEvent(_ body: () async throws -> Void) async throws {
        let created = try await google.call("POST", "calendars/primary/events?sendUpdates=none", body: primaryEvent)
        let id = try #require(created.object["id"] as? String, "creating the event answered \(created.status)")
        func remove() async throws {
            let status = try await google.call("DELETE", "calendars/primary/events/\(id)?sendUpdates=none").status
            #expect(status == 204 || status == 410, "DELETE \(id) answered \(status)")
        }
        do {
            try await body()
        } catch {
            try await remove()
            throw error
        }
        try await remove()
    }

    func register(_ token: String, environment: String = "sandbox", bundleID: String = monetaBundleID) async throws -> (status: Int, object: Object) {
        try await send("POST", "v1/devices", ["token": token, "environment": environment, "bundleId": bundleID])
    }

    func forget(_ token: String) async throws -> Int {
        try await send("DELETE", "v1/devices/\(token)").status
    }

    @Test func googleHookReachesTheSocket() async throws {
        let socket = openSocket(google.backend, session: google.session)
        defer { socket.cancel(with: .goingAway, reason: nil) }
        let hello = object(try await nextText(on: socket, within: hookDeadline) { _ in true })
        #expect(hello["type"] as? String == "hello")
        #expect(hello["seq"] is Int)

        try await socket.send(.string("ping"))
        _ = try await nextText(on: socket, within: hookDeadline) { $0 == "pong" }

        let primary = try await watchSelectedCalendars()
        try await withPrimaryEvent {
            let dirty = object(try await nextText(on: socket, within: hookDeadline) { text in
                let notice = object(text)
                return notice["type"] as? String == "calendarsDirty" && (notice["calendars"] as? [String] ?? []).contains(primary)
            })
            #expect(dirty["accountId"] as? String == account)
        }

        let impostor = google.session.prefix { $0 != "." } + "." + wrongSessionSecret
        let refused = openSocket(google.backend, session: impostor)
        defer { refused.cancel(with: .goingAway, reason: nil) }
        await #expect(throws: (any Error).self) { try await refused.receive() }
        #expect((refused.response as? HTTPURLResponse)?.statusCode == 401)
    }

    @Test func mintReturnsATokenGoogleAcceptsAndReusesIt() async throws {
        let first = try await mintToken()
        let second = try await mintToken()
        #expect(first.accessToken == second.accessToken)
        #expect(first.expiresAt == second.expiresAt)
        #expect(first.expiresAt > Date.now.timeIntervalSince1970 * 1000 + reuseMarginMilliseconds)
        #expect(try await googleAccepts(first.accessToken))

        let unknown = try await send("POST", "v1/accounts/\(unknownAccount)/token")
        #expect(unknown.status == 404)
        #expect(unknown.object["error"] as? String == "account not found")
        #expect(try await send("POST", "v1/accounts/not-an-account/token").status == 400)
        #expect(try await request("POST", google.backend.appending(path: "v1/accounts/\(account)/token"), bearer: nil).status == 401)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MONETA_E2E_SLOW"] != nil), .timeLimit(.minutes(60)))
    func mintRefreshesNearExpiry() async throws {
        let old = try await mintToken()
        let refreshAt = (old.expiresAt - reuseMarginMilliseconds + refreshSlackMilliseconds) / 1000
        try await Task.sleep(for: .seconds(refreshAt - Date.now.timeIntervalSince1970))

        let fresh = try await withThrowingTaskGroup(of: (accessToken: String, expiresAt: Double).self) { group in
            for _ in 0..<concurrentMints { group.addTask { try await mintToken() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(fresh.map(\.accessToken)).count == 1)
        let token = try #require(fresh.first)
        #expect(token.accessToken != old.accessToken)
        #expect(token.expiresAt > old.expiresAt)
        #expect(try await googleAccepts(token.accessToken))
    }

    @Test func registersUpdatesAndRemovesADevice() async throws {
        let token = fakeDeviceToken()
        do {
            let registered = try await register(token.uppercased())
            #expect(registered.status == 200)
            #expect((registered.object["device"] as? Object)?["token"] as? String == token)

            let updated = try await register(token, environment: "production")
            #expect(updated.status == 200)
            #expect((updated.object["device"] as? Object)?["environment"] as? String == "production")

            #expect(try await register(fakeDeviceToken(), bundleID: "com.example.elsewhere").status == 400)
            #expect(try await register("not-a-device-token").status == 400)
        } catch {
            _ = try? await forget(token)
            throw error
        }
        #expect(try await forget(token) == 204)
        #expect(try await forget(token) == 204)
    }
}

private func fakeDeviceToken() -> String {
    (0..<deviceTokenBytes).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
}

private func object(_ text: String) -> Object {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? Object ?? [:]
}

private func openSocket(_ backend: URL, session: String) -> URLSessionWebSocketTask {
    var request = URLRequest(url: backend.appending(path: "v1/socket"))
    request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization")
    let socket = URLSession.shared.webSocketTask(with: request)
    socket.resume()
    return socket
}

private func nextText(on socket: URLSessionWebSocketTask, within limit: Duration, where matches: (String) -> Bool) async throws -> String {
    let timer = Task {
        try await Task.sleep(for: limit)
        socket.cancel(with: .goingAway, reason: nil)
    }
    defer { timer.cancel() }
    while true {
        if case .string(let text) = try await socket.receive(), matches(text) { return text }
    }
}
