import Foundation

public struct SearchQuery: Equatable, Sendable {
    private static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    private static let lead = 4

    public let text: String
    let words: [String]
    private let bytes: [[UInt8]]

    public init(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        words = Self.fold(self.text).split(whereSeparator: \.isWhitespace).map(String.init)
        bytes = words.map { Array($0.utf8) }
    }

    public var isEmpty: Bool { words.isEmpty }

    static func fold(_ text: String) -> String { text.folding(options: folding, locale: nil) }

    func isFound(in folded: [UInt8]) -> Bool {
        bytes.allSatisfy { Self.contains(folded, $0) }
    }

    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        guard text.count >= word.count else { return false }
        return (0...text.count - word.count).contains { start in
            text[start] == word[0] && word.indices.allSatisfy { text[start + $0] == word[$0] }
        }
    }

    func starts(_ folded: String) -> Bool { folded.hasPrefix(words.joined(separator: " ")) }

    public func pieces(of text: String) -> [(text: String, matched: Bool)] {
        var pieces: [(text: String, matched: Bool)] = []
        var start = text.startIndex
        while let next = words.compactMap({ text.range(of: $0, options: Self.folding, range: start..<text.endIndex) })
            .min(by: { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }), !next.isEmpty {
            if start < next.lowerBound { pieces.append((String(text[start..<next.lowerBound]), false)) }
            pieces.append((String(text[next]), true))
            start = next.upperBound
        }
        if start < text.endIndex { pieces.append((String(text[start...]), false)) }
        return pieces
    }

    func excerpt(of text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = words.compactMap({ line.range(of: $0, options: Self.folding)?.lowerBound }).min() else { continue }
            let before = line[..<match].split(separator: " ", omittingEmptySubsequences: false)
            guard before.count > Self.lead else { return String(line) }
            return "\u{2026}" + before.suffix(Self.lead).joined(separator: " ") + line[match...]
        }
        return nil
    }
}
