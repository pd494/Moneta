enum Spelling {
    static func edits(from typed: String, to word: String, unfinished: Bool = false) -> Int? {
        let typed = Array(typed.unicodeScalars), word = Array(word.unicodeScalars)
        guard typed.count > 2, word.count > 2, (typed + word).allSatisfy(\.properties.isAlphabetic) else { return nil }
        guard typed.count > 4 || typed[0] == word[0] else { return nil }
        if typed.count == 3 { return word == [typed[0], typed[2], typed[1]] && word != typed ? 1 : nil }
        let allowed = typed.count < 8 ? 1 : 2
        guard typed.count - word.count <= allowed, unfinished || word.count - typed.count <= allowed else { return nil }
        let last = lastRow(typed, Array(word.prefix(typed.count + allowed)))
        let fewest = unfinished ? last.min()! : last.last!
        return fewest <= allowed ? fewest : nil
    }

    private static func lastRow(_ typed: [Unicode.Scalar], _ word: [Unicode.Scalar]) -> [Int] {
        var before: [Int] = []
        var above = Array(0...word.count)
        for row in 1...typed.count {
            var current = [row]
            for column in 1...word.count {
                let same = typed[row - 1] == word[column - 1]
                var fewest = min(above[column] + 1, current[column - 1] + 1, above[column - 1] + (same ? 0 : 1))
                if row > 1, column > 1, typed[row - 1] == word[column - 2], typed[row - 2] == word[column - 1] {
                    fewest = min(fewest, before[column - 2] + 1)
                }
                current.append(fewest)
            }
            (before, above) = (above, current)
        }
        return above
    }
}
