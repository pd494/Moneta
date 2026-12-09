import Foundation
import MonetaCore

struct LoopbackPresenter: AuthorizationPresenter {
    struct Browser: Sendable {
        let show: @Sendable (URL) throws -> Void

        static let system = Browser { url in
            let open = Process()
            open.executableURL = URL(filePath: "/usr/bin/open")
            open.arguments = [url.absoluteString]
            try open.run()
        }

        static let printed = Browser { url in
            FileHandle.standardError.write(Data("Open this URL in a browser to continue:\n\(url.absoluteString)\n".utf8))
        }
    }

    var browser: Browser
    var timeout: Duration = .seconds(300)

    func authorize(start: @escaping @Sendable (URL) async throws -> URL) async throws -> URL {
        let listener = try LoopbackListener()
        defer { listener.stop() }
        let port = try await listener.start()
        let returnURL = URL(string: "http://127.0.0.1:\(port)\(LoopbackListener.callbackPath)")!
        try browser.show(try await start(returnURL))
        return try await listener.firstCallback(timeout: timeout)
    }
}
