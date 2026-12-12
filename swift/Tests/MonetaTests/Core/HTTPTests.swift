import Foundation
import Testing

@testable import Moneta

@Test func refusesToSendOverHTTPToARemoteHost() async {
    await #expect(throws: HTTPError.self) {
        try await send("GET", URL(string: "http://moneta.example.com/v1/me")!, bearer: "secret", as: JSON.self)
    }
}

@Test(arguments: [
    ("https://a.example.com/x", "https://a.example.com/y", true),
    ("https://a.example.com:8443/x", "https://a.example.com/y", false),
    ("https://a.example.com:8443/x", "https://a.example.com:8443/y", true),
    ("https://a.example.com/x", "https://b.example.com/x", false),
    ("https://a.example.com/x", "http://a.example.com/x", false),
])
func comparesSchemeHostAndPort(from: String, to: String, same: Bool) {
    #expect(sameOrigin(URL(string: from), URL(string: to)) == same)
}

@Test(arguments: [
    (#"{"error":"invalid session"}"#, "401 invalid session"),
    ("<html>bad gateway</html>", "401 <html>bad gateway</html>"),
])
func readsTheBackendErrorOrShowsTheBody(body: String, description: String) {
    #expect(failure(401, Data(body.utf8)).errorDescription == description)
}
