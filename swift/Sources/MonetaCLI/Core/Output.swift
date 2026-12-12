import ArgumentParser
import Foundation
import Moneta

let moneta = Moneta(backend: URL(string: ProcessInfo.processInfo.environment["MONETA_BACKEND"] ?? "http://localhost:8787")!)

struct Output: ParsableArguments {
    @Flag(help: "Print JSON.") var json = false

    func emit<T: Encodable>(_ value: T, _ lines: [String]) throws {
        if json { return print(try jsonText(value)) }
        for line in lines { print(textLine(line)) }
    }
}

func jsonText<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self).unicodeScalars
        .map { (0x7F...0x9F).contains($0.value) ? "\\u00" + String($0.value, radix: 16) : String($0) }.joined()
}

func textLine(_ text: String) -> String {
    printable(text).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: "\\n")
}

extension Account {
    var line: String { [id, kind.rawValue, email, status].joined(separator: "\t") }
}
