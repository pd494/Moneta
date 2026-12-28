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

@Test func readsTheGoogleErrorReason() {
    let body = #"{"error":{"code":403,"message":"Rate Limit Exceeded","errors":[{"reason":"rateLimitExceeded","message":"Rate Limit Exceeded"}]}}"#
    #expect(failure(403, Data(body.utf8), provider: "Google").errorDescription == "Google: 403 rateLimitExceeded: Rate Limit Exceeded")
    let status = #"{"error":{"code":404,"message":"Not Found","status":"NOT_FOUND"}}"#
    #expect(failure(404, Data(status.utf8)).reason == "NOT_FOUND")
}

@Test func queryEncodesAPlus() {
    let url = withQuery(URL(string: "https://example.com/x")!, ["text": "a+b c"])
    #expect(url.absoluteString == "https://example.com/x?text=a%2Bb%20c")
}

@Test func rateLimitWaitDoublesHonorsRetryAfterAndGivesUp() {
    #expect(rateLimitWait(429, nil, attempt: 0) == .seconds(1))
    #expect(rateLimitWait(403, "userRateLimitExceeded", attempt: 5) == .seconds(32))
    #expect(rateLimitWait(403, "rateLimitExceeded", attempt: 6) == nil)
    #expect(rateLimitWait(429, "quotaExceeded", attempt: 0) == nil)
    #expect(rateLimitWait(500, nil, attempt: 0) == nil)
    #expect(rateLimitWait(429, nil, attempt: 0, retryAfter: "7") == .seconds(7))
    #expect(rateLimitWait(429, nil, attempt: 3, retryAfter: "2") == .seconds(8))
    #expect(rateLimitWait(429, nil, attempt: 0, retryAfter: "86400") == .seconds(60))
}

@Test func readsTheGitHubError() {
    let body = #"{"message":"Validation Failed","errors":[{"resource":"Issue","code":"custom","message":"state is invalid"}]}"#
    #expect(failure(422, Data(body.utf8), provider: "GitHub").errorDescription == "GitHub: 422 state is invalid: Validation Failed")
    let plain = #"{"message":"Not Found","documentation_url":"https://docs.github.com"}"#
    #expect(failure(404, Data(plain.utf8), provider: "GitHub").errorDescription == "GitHub: 404 Not Found")
}

@Test func readsTheLinearError() {
    let body = #"{"errors":[{"message":"Authentication required","extensions":{"code":"AUTHENTICATION_ERROR"}}]}"#
    #expect(failure(400, Data(body.utf8), provider: "Linear").errorDescription == "Linear: 400 Authentication required")
}
