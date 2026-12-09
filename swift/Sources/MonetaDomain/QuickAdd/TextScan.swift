import Foundation

struct Pattern: Sendable {
    nonisolated(unsafe) let regex: Regex<AnyRegexOutput>

    init(_ source: String) {
        do {
            regex = try Regex(source).ignoresCase()
        } catch {
            preconditionFailure("invalid grammar pattern \(source)")
        }
    }
}

extension Regex<AnyRegexOutput>.Match {
    func text(_ name: String) -> String? { output[name]?.substring.map(String.init) }
    func number(_ name: String) -> Int? { text(name).flatMap { Int($0) } }
}

struct TextScan {
    typealias Match = Regex<AnyRegexOutput>.Match

    let text: String
    private(set) var tokens: [QuickAdd.Token] = []

    init(_ text: String) { self.text = text }

    mutating func take<Value>(
        _ pattern: Pattern,
        as meaning: QuickAdd.Token.Meaning,
        within region: Range<String.Index>? = nil,
        parse: (Match) -> Value?
    ) -> Value? {
        let searched = region.map { text[$0] } ?? text[...]
        for match in searched.matches(of: pattern.regex) where !startsInsideWord(match.range) && !overlapsToken(match.range) {
            if let value = parse(match) {
                tokens.append(QuickAdd.Token(range: match.range, meaning: meaning))
                return value
            }
        }
        return nil
    }

    private func overlapsToken(_ range: Range<String.Index>) -> Bool {
        tokens.contains { $0.range.overlaps(range) }
    }

    private func startsInsideWord(_ range: Range<String.Index>) -> Bool {
        guard range.lowerBound > text.startIndex else { return false }
        let previous = text[text.index(before: range.lowerBound)]
        return previous.isLetter || previous.isNumber || Self.wordGlue.contains(previous)
    }

    var remainingRuns: [Range<String.Index>] {
        var runs: [Range<String.Index>] = []
        var cursor = text.startIndex
        for range in tokens.map(\.range).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if cursor < range.lowerBound { runs.append(cursor..<range.lowerBound) }
            cursor = max(cursor, range.upperBound)
        }
        if cursor < text.endIndex { runs.append(cursor..<text.endIndex) }
        return runs
    }

    var remainingText: String {
        let words = remainingRuns.flatMap { text[$0].split(whereSeparator: \.isWhitespace) }
        return words.joined(separator: " ").trimmingCharacters(in: Self.looseEdges)
    }

    var isFullyConsumed: Bool { remainingText.isEmpty }

    private static let wordGlue: Set<Character> = ["_", "@", "/", ".", ":", "#", "+", "-"]
    private static let looseEdges = CharacterSet(charactersIn: ",;:-–— ")
}
