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
    ("https://a.example.com/x", "https://a.example.com:8443/y", false),
    ("https://a.example.com:8443/x", "https://a.example.com:8443/y", true),
    ("https://a.example.com/x", "https://b.example.com/x", false),
    ("https://a.example.com/x", "http://a.example.com/x", false),
])
func comparesSchemeHostAndPort(from: String, to: String, same: Bool) {
    #expect(sameOrigin(URL(string: from), URL(string: to)) == same)
}

@Test func errorTextDropsControlCharacters() {
    #expect(HTTPError(502, "bad\u{1B}]0;title\u{07}gateway").localizedDescription == "502 bad]0;titlegateway")
}

@Test func waitsTwiceAsLongAfterEachRateLimitAndGivesUpAfterSixTries() {
    #expect(rateLimitWait(429, nil, attempt: 0) == .seconds(1))
    #expect(rateLimitWait(403, "rateLimitExceeded", attempt: 2) == .seconds(4))
    #expect(rateLimitWait(403, "userRateLimitExceeded", attempt: 5) == .seconds(32))
    #expect(rateLimitWait(403, "rateLimitExceeded", attempt: 6) == nil)
    #expect(rateLimitWait(403, "quotaExceeded", attempt: 0) == nil)
    #expect(rateLimitWait(429, "quotaExceeded", attempt: 0) == nil)
    #expect(rateLimitWait(500, nil, attempt: 0) == nil)
}

@Test func waitsAsLongAsRetryAfterAsksWhenItIsLonger() {
    #expect(rateLimitWait(429, nil, attempt: 0, retryAfter: "7") == .seconds(7))
    #expect(rateLimitWait(429, nil, attempt: 3, retryAfter: "2") == .seconds(8))
    #expect(rateLimitWait(429, nil, attempt: 0, retryAfter: "soon") == .seconds(1))
    #expect(rateLimitWait(429, nil, attempt: 0, retryAfter: "86400") == .seconds(60))
}
