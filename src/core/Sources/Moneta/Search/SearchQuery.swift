import Foundation

public struct SearchQuery: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        let text: String
        var misspelled: Set<String> = []
        var similar: Set<String> = []

        func range(in text: Substring) -> Range<String.Index>? {
            earliest([misspelled, similar].joined().map { Self.wholeWord($0, in: text) } + [text.range(of: self.text, options: folding)])
        }

        private static func wholeWord(_ word: String, in text: Substring) -> Range<String.Index>? {
            var rest = text
            while let range = rest.range(of: word, options: folding) {
                let isWhole = text[..<range.lowerBound].last?.isLetter != true && text[range.upperBound...].first?.isLetter != true
                if isWhole { return range }
                rest = text[range.upperBound...]
            }
            return nil
        }
    }

    private static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    private static let lead = 4
    private static let fillers: Set = ["a", "an", "and", "at", "about", "by", "for", "from", "in", "my", "of", "on", "or", "the", "to", "with"]

    public let text: String
    var words: [Word]

    public init(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        words = Self.fold(self.text).split(whereSeparator: \.isWhitespace).map { Word(text: String($0)) }
    }

    public var isEmpty: Bool { words.isEmpty }

    var withoutFillers: SearchQuery {
        var query = self
        query.words.removeAll { Self.fillers.contains($0.text) }
        return query
    }

    static func fold(_ text: String) -> String { text.folding(options: folding, locale: nil) }

    func starts(_ folded: String) -> Bool { folded.hasPrefix(words.map(\.text).joined(separator: " ")) }

    public func pieces(of text: String) -> [(text: String, matched: Bool)] {
        var pieces: [(text: String, matched: Bool)] = []
        var start = text.startIndex
        while let next = first(of: words, in: text[start...]), !next.isEmpty {
            if start < next.lowerBound { pieces.append((String(text[start..<next.lowerBound]), false)) }
            pieces.append((String(text[next]), true))
            start = next.upperBound
        }
        if start < text.endIndex { pieces.append((String(text[start...]), false)) }
        return pieces
    }

    func excerpt(of texts: [String], missingFrom title: String) -> String? {
        let missing = words.filter { $0.range(in: title[...]) == nil }
        for line in texts.flatMap({ $0.split(whereSeparator: \.isNewline) }) {
            guard let match = first(of: missing, in: line)?.lowerBound else { continue }
            let before = line[..<match].split(separator: " ", omittingEmptySubsequences: false)
            guard before.count > Self.lead else { return String(line) }
            return "\u{2026}" + before.suffix(Self.lead).joined(separator: " ") + line[match...]
        }
        return nil
    }

    private func first(of words: [Word], in text: Substring) -> Range<String.Index>? {
        Self.earliest(words.map { $0.range(in: text) })
    }

    private static func earliest(_ ranges: [Range<String.Index>?]) -> Range<String.Index>? {
        ranges.compactMap(\.self).min { ($0.lowerBound, $1.upperBound) < ($1.lowerBound, $0.upperBound) }
    }
}
