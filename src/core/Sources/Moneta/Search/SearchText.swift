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

    private static func words(in folded: String) -> [String] {
        folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func joined(_ words: [String]) -> [UInt8] { Array((" " + words.joined(separator: " ") + " ").utf8) }

    private static func contains(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        guard text.count >= word.count else { return false }
        return (0...text.count - word.count).contains { start in
            text[start] == word[0] && word.indices.allSatisfy { text[start + $0] == word[$0] }
        }
    }
}
