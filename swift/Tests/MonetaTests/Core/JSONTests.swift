import Foundation
import Testing

@testable import Moneta

@Test func decodingThenEncodingKeepsEveryCaseAndExplicitNull() throws {
    let text = #"{"a":[1,"two",true,null],"b":{"c":"d"},"e":null}"#
    let value = try JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(String(decoding: try encoder.encode(value), as: UTF8.self) == text)
}
