import Foundation
import MonetaCore
@testable import MonetaCLI
import Synchronization
import Testing

struct AuthLoopbackPresenterTests {
    final class Visitor: Sendable {
        private let visits = Mutex<[Task<(Data, HTTPURLResponse), any Error>]>([])

        func visit(_ url: URL) {
            let visit = Task {
                let (data, response) = try await URLSession.shared.data(from: url)
                return (data, response as! HTTPURLResponse)
            }
            visits.withLock { $0.append(visit) }
        }

        func responses() async throws -> [(body: String, status: Int)] {
            let all = visits.withLock { $0 }
            return try await all.asyncMap { visit in
                let (data, response) = try await visit.value
                return (String(decoding: data, as: UTF8.self), response.statusCode)
            }
        }
    }

    static let start = URL(string: "https://backend.test/v1/oauth/google/start")!
    static let silent = LoopbackPresenter.Browser { _ in }

    @Test
    func `the presenter returns the callback that carries a session and thanks the user`() async throws {
        let visitor = Visitor()
        let presenter = LoopbackPresenter(browser: Self.silent)

        let callback = try await presenter.authorize { returnURL in
            visitor.visit(URL(string: returnURL.absoluteString + "?session=mt_a.b")!)
            return Self.start
        }

        #expect(callback.path == "/cb")
        #expect(URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "mt_a.b")
        let response = try #require(try await visitor.responses().first)
        #expect(response.status == 200)
        #expect(response.body.contains("You can close this tab"))
    }

    @Test
    func `the return URL is a loopback address with a port and the callback path`() async throws {
        let visitor = Visitor()
        let seen = Mutex<URL?>(nil)

        _ = try await LoopbackPresenter(browser: Self.silent).authorize { returnURL in
            seen.withLock { $0 = returnURL }
            visitor.visit(URL(string: returnURL.absoluteString + "?account=abc")!)
            return Self.start
        }

        let url = try #require(seen.withLock { $0 })
        #expect(url.scheme == "http")
        #expect(url.host() == "127.0.0.1")
        #expect(url.port.map { $0 > 0 } == true)
        #expect(url.path == "/cb")
    }

    @Test
    func `requests without a result are ignored and the listener keeps waiting`() async throws {
        let visitor = Visitor()

        let callback = try await LoopbackPresenter(browser: Self.silent).authorize { returnURL in
            let root = URL(string: "http://127.0.0.1:\(returnURL.port!)")!
            visitor.visit(root.appending(path: "favicon.ico"))
            visitor.visit(returnURL)
            visitor.visit(URL(string: returnURL.absoluteString + "?error=access_denied")!)
            return Self.start
        }

        #expect(callback.query == "error=access_denied")
        #expect(try await visitor.responses().map(\.status).sorted() == [200, 404, 404])
    }

    @Test
    func `the browser is shown the start URL`() async throws {
        let visitor = Visitor()
        let shown = Mutex<[URL]>([])
        let presenter = LoopbackPresenter(browser: .init { url in
            shown.withLock { $0.append(url) }
        })

        _ = try await presenter.authorize { returnURL in
            visitor.visit(URL(string: returnURL.absoluteString + "?session=mt_a.b")!)
            return Self.start
        }

        #expect(shown.withLock { $0 } == [Self.start])
    }

    @Test
    func `the presenter times out when the browser never answers`() async throws {
        let presenter = LoopbackPresenter(browser: Self.silent, timeout: .milliseconds(200))

        await #expect(throws: MonetaError.authorizationFailed("Timed out waiting for the browser.")) {
            try await presenter.authorize { _ in Self.start }
        }
    }
}

extension Sequence where Element: Sendable {
    fileprivate func asyncMap<Result>(_ transform: (Element) async throws -> Result) async rethrows -> [Result] {
        var results: [Result] = []
        for element in self { results.append(try await transform(element)) }
        return results
    }
}
