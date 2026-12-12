import Foundation

package actor Moneta {
    let backend: URL
    let sessionFile: String?
    var session: Result<String?, any Error>

    package init(backend: URL, sessionFile: String? = ProcessInfo.processInfo.environment["MONETA_SESSION_FILE"]) {
        self.backend = backend
        self.sessionFile = sessionFile
        session = Result { try Self.storedSession(file: sessionFile) }
    }

    nonisolated func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }
}
