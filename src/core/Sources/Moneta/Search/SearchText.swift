struct SearchText: Sendable {
    struct Matcher {
        private let typed: [UInt8]
        private let misspelled: [[UInt8]]
        private let similar: [[UInt8]]

        init(_ word: SearchQuery.Word) {
            typed = Array(word.text.utf8)
            misspelled = word.misspelled.map { SearchText.joined([$0]) }
            similar = word.similar.map { SearchText.joined([$0]) }
        }

        func matches(_ text: SearchText) -> Bool {
            SearchText.contains(text.everything, typed)
                || misspelled.contains { SearchText.contains(text.names, $0) }
                || similar.contains { SearchText.contains(text.titleWords, $0) }
        }
    }

    let title: String
    let words: [String]
    private let everything: [UInt8]
    private let names: [UInt8]
    private let titleWords: [UInt8]

    init(title: String, names: [String] = [], details: [String]) {
        self.title = SearchQuery.fold(title)
        let inTitle = Self.words(in: self.title)
        words = inTitle + names.flatMap { Self.words(in: SearchQuery.fold($0)) }
        titleWords = Self.joined(inTitle)
        self.names = Self.joined(words)
        everything = Array(([self.title] + details.map(SearchQuery.fold)).joined(separator: "\n").utf8)
    }

    func contains(_ word: String) -> Bool { Self.contains(everything, Array(word.utf8)) }

    func hasWord(startingWith start: String) -> Bool {
        let start = Array(start.utf8)
        return Self.contains(everything, start) { $0 == 0 || !Self.isLetterOrDigit(everything[$0 - 1]) }
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        byte >= 0x80 || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }

    private static func words(in folded: String) -> [String] {
        folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func joined(_ words: [String]) -> [UInt8] { Array((" " + words.joined(separator: " ") + " ").utf8) }

    private static func contains(_ text: [UInt8], _ word: [UInt8], where fits: (Int) -> Bool = { _ in true }) -> Bool {
        guard text.count >= word.count else { return false }
        return (0...text.count - word.count).contains { start in
            text[start] == word[0] && word.indices.allSatisfy { text[start + $0] == word[$0] } && fits(start)
        }
    }
}
