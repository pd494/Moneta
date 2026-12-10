import Foundation
import Testing

@testable import Moneta

@Test func explicitNullSurvivesEncoding() throws {
    let body: JSON = ["description": .null, "summary": .string("x")]
    let text = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
    #expect(text.contains("\"description\":null"))
}

@Test func decodingThenEncodingKeepsEveryCase() throws {
    let text = #"{"a":[1,"two",true,null],"b":{"c":"d"}}"#
    let value = try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(String(decoding: try encoder.encode(value), as: UTF8.self) == text)
}
