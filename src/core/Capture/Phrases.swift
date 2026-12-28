import Foundation

struct Phrases {
    private static let firstMask: UInt32 = 0xE000
    private static let edges = CharacterSet(charactersIn: " ,.:;-")

    let readable: String
    private(set) var ranges: [Range<String.Index>] = []
    private let text: String
    private let words: [Substring]
    private let masks: [Character: Substring]
    private var left: [(position: Int, word: String)]

    init(in text: String, plain: [String]) {
        let words = text.split(whereSeparator: \.isWhitespace)
        var masks: [Character: Substring] = [:]
        var shown = words.map(String.init)
        for phrase in plain {
            let wanted = phrase.split(whereSeparator: \.isWhitespace).map(Self.bare)
            guard !wanted.isEmpty, let first = shown.indices.first(where: { shown[$0...].prefix(wanted.count).map(Self.bare) == wanted }) else { continue }
            for position in first..<first + wanted.count {
                let mask = Character(Unicode.Scalar(Self.firstMask + UInt32(masks.count))!)
                masks[mask] = words[position]
                shown[position] = String(mask)
            }
        }
        self.text = text
        self.words = words
        self.masks = masks
        left = shown.enumerated().map { ($0, Self.bare($1)) }
        readable = masks.isEmpty ? text : shown.joined(separator: " ")
    }

    mutating func take(leaving rest: String) {
        let kept = rest.split(whereSeparator: \.isWhitespace).map(Self.bare)
        let removed = kept.difference(from: left.map(\.word)).removals.map { if case .remove(let offset, _, _) = $0 { offset } else { 0 } }
        var runs: [ClosedRange<Int>] = []
        for offset in removed.sorted() {
            if let run = runs.last, run.upperBound + 1 == offset, left[run.upperBound].position + 1 == left[offset].position {
                runs[runs.count - 1] = run.lowerBound...offset
            } else {
                runs.append(offset...offset)
            }
        }
        var free = 0
        for index in runs.indices {
            var run = runs[index]
            while run.lowerBound > free, left[run.lowerBound - 1].position + 1 == left[run.lowerBound].position, left[run.lowerBound - 1].word == left[run.upperBound].word {
                run = run.lowerBound - 1...run.upperBound - 1
            }
            free = run.upperBound + 1
            runs[index] = run
            if let range = range(of: run) { ranges.append(range) }
        }
        for run in runs.reversed() { left.removeSubrange(run) }
    }

    func restored(_ masked: String) -> String {
        masks.isEmpty ? masked : masked.map { masks[$0].map(String.init) ?? String($0) }.joined()
    }

    private func range(of run: ClosedRange<Int>) -> Range<String.Index>? {
        let taken = run.filter { !left[$0].word.isEmpty }.map { words[left[$0].position] }
        guard let first = taken.first, let last = taken.last,
            let start = first.unicodeScalars.firstIndex(where: { !Self.edges.contains($0) }),
            let end = last.unicodeScalars.lastIndex(where: { !Self.edges.contains($0) })
        else { return nil }
        return start..<text.unicodeScalars.index(after: end)
    }

    private static func bare(_ word: some StringProtocol) -> String { word.trimmingCharacters(in: edges) }
}
