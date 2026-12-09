import Foundation
import MonetaDomain
import Testing

struct EventIDTests {
    @Test func `a generated id is 26 lowercase base32hex characters`() {
        let id = EventID.generate()
        #expect(id.rawValue.count == 26)
        #expect(id.rawValue.allSatisfy { "0123456789abcdefghijklmnopqrstuv".contains($0) })
        #expect(EventID(id.rawValue) == id)
        #expect(EventID("3fq9h1r7v0c5qk1d2m3n4o5p6q") != nil)
    }

    @Test func `generated ids are unique`() {
        let now = Date()
        let ids = Set((0..<10_000).map { _ in EventID.generate(at: now) })
        #expect(ids.count == 10_000)
    }

    @Test func `ids generated later sort after earlier ones`() {
        let earlier = EventID.generate(at: Date(timeIntervalSince1970: 1_797_000_000))
        let later = EventID.generate(at: Date(timeIntervalSince1970: 1_797_000_001))
        #expect(earlier.rawValue < later.rawValue)
    }

    @Test(arguments: ["abcd", "ABCDEFGH", "abcdefgw", "abc_20261214t090000z", String(repeating: "a", count: 1025)])
    func `ids outside the google event id rules are rejected`(text: String) {
        #expect(EventID(text) == nil)
    }
}
