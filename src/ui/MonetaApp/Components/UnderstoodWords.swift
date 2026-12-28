import SwiftUI

struct Understood: Equatable {
    let text: String
    let phrases: [Range<String.Index>]
    let spoken: String

    func phrases(in typed: String) -> [Range<String.Index>] {
        guard typed != text else { return phrases }
        return phrases.compactMap { phrase in
            let place = NSRange(phrase, in: text)
            guard let same = Range(place, in: typed), typed[same] == text[phrase] else { return nil }
            return same
        }
    }
}

extension View {
    func tints(_ understood: Understood?, in text: Binding<String>, color: Color, plain: Binding<[String]>) -> some View {
        modifier(UnderstoodWords(understood: understood, text: text, color: color, plain: plain))
    }
}

private struct UnderstoodWords: ViewModifier {
    let understood: Understood?
    @Binding var text: String
    let color: Color
    @Binding var plain: [String]
    @State private var erasing: String?

    func body(content: Content) -> some View {
        let phrases = understood?.phrases(in: text) ?? []
        content
            .background { WordTint(words: phrases.map(words), color: UIColor(color)) { keep(phrases[$0]) } }
            .onChange(of: text) { old, new in
                if let last = phrase(erasedFrom: old, leaving: new) {
                    Task {
                        text = old
                        plain.append(last)
                    }
                } else if old.hasPrefix(new) {
                    plain = plain.compactMap { new.contains($0) ? $0 : shortened($0, from: old, to: new) }
                } else {
                    plain.removeAll { $0 == erasing || !new.contains($0) }
                    erasing = nil
                }
            }
            .onChange(of: understood?.spoken) { _, spoken in
                if let spoken, !spoken.isEmpty { AccessibilityNotification.Announcement(spoken).post() }
            }
            .accessibilityActions {
                ForEach(phrases, id: \.lowerBound) { phrase in
                    Button("Keep \u{201C}\(text[phrase])\u{201D} as plain text") { keep(phrase) }
                }
            }
    }

    private func words(of phrase: Range<String.Index>) -> [NSRange] {
        text[phrase].split(whereSeparator: \.isWhitespace).map { NSRange($0.startIndex..<$0.endIndex, in: text) }
    }

    private func keep(_ phrase: Range<String.Index>) { plain.append(String(text[phrase])) }

    private func shortened(_ phrase: String, from old: String, to new: String) -> String? {
        guard old.hasSuffix(phrase) else { return nil }
        let rest = phrase.dropLast(old.count - new.count).trimmingCharacters(in: .whitespaces)
        erasing = rest
        return rest.isEmpty ? nil : rest
    }

    private func phrase(erasedFrom old: String, leaving new: String) -> String? {
        guard new == old.dropLast(), let last = understood?.phrases(in: old).first(where: { $0.upperBound == old.endIndex }) else { return nil }
        let phrase = String(old[last])
        return plain.contains(phrase) ? nil : phrase
    }
}

private struct WordTint: UIViewRepresentable {
    let words: [[NSRange]]
    let color: UIColor
    let tap: (Int) -> Void

    func makeUIView(context: Context) -> WordTintView { WordTintView() }

    func updateUIView(_ view: WordTintView, context: Context) {
        (view.words, view.color, view.tap) = (words, color, tap)
        Task { view.draw() }
    }

    static func dismantleUIView(_ view: WordTintView, coordinator: ()) { view.clear() }
}

private final class WordTintView: UIView, UIGestureRecognizerDelegate {
    private static let margin: CGFloat = 2
    private static let reach: CGFloat = 6
    private static let radius: CGFloat = 5

    var words: [[NSRange]] = []
    var color = UIColor.clear
    var tap: (Int) -> Void = { _ in }
    private weak var field: UITextView?
    private var marks: [(phrase: Int, view: UIView)] = []
    private lazy var press = UITapGestureRecognizer(target: self, action: #selector(pressed))

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        press.delegate = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        draw()
    }

    func draw() {
        if field?.window == nil {
            clear()
            guard !words.isEmpty, let found = findField() else { return }
            field = found
            found.addGestureRecognizer(press)
        }
        guard let field else { return }
        field.layoutIfNeeded()
        let frames = words.indices.flatMap { phrase in lines(of: words[phrase], in: field).map { (phrase, $0) } }
        while marks.count > frames.count { marks.removeLast().view.removeFromSuperview() }
        for (index, (phrase, frame)) in frames.enumerated() {
            if index == marks.count { marks.append((phrase, mark(in: field))) }
            marks[index].phrase = phrase
            marks[index].view.frame = frame
            marks[index].view.backgroundColor = color
        }
    }

    func clear() {
        marks.forEach { $0.view.removeFromSuperview() }
        marks = []
        field?.removeGestureRecognizer(press)
        field = nil
    }

    private func mark(in field: UITextView) -> UIView {
        let mark = UIView()
        mark.isUserInteractionEnabled = false
        mark.layer.cornerRadius = Self.radius
        mark.layer.cornerCurve = .continuous
        mark.alpha = 0
        field.insertSubview(mark, at: 0)
        UIView.animate(withDuration: 0.15) { mark.alpha = 1 }
        return mark
    }

    private func lines(of words: [NSRange], in field: UITextView) -> [CGRect] {
        var lines: [CGRect] = []
        for word in words {
            guard let start = field.position(from: field.beginningOfDocument, offset: word.location), let end = field.position(from: start, offset: word.length),
                let range = field.textRange(from: start, to: end)
            else { continue }
            let rect = field.convert(field.firstRect(for: range), from: field.textInputView)
            guard !rect.isNull, !rect.isInfinite, rect.width > 0 else { continue }
            if let line = lines.last, abs(line.midY - rect.midY) < rect.height / 2 {
                lines[lines.count - 1] = line.union(rect)
            } else {
                lines.append(rect)
            }
        }
        return lines.map { $0.insetBy(dx: -Self.margin, dy: 1) }
    }

    private func findField() -> UITextView? {
        guard window != nil else { return nil }
        let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
        var ancestor = superview
        while let view = ancestor {
            if let found = Self.fields(in: view).first(where: { $0.convert($0.bounds, to: nil).contains(center) }) { return found }
            ancestor = view.superview
        }
        return nil
    }

    private static func fields(in view: UIView) -> [UITextView] {
        if let field = view as? UITextView { return [field] }
        return view.subviews.flatMap(fields)
    }

    private func phrase(at point: CGPoint) -> Int? { marks.first { $0.view.frame.insetBy(dx: 0, dy: -Self.reach).contains(point) }?.phrase }

    @objc private func pressed() {
        guard let field, let phrase = phrase(at: press.location(in: field)), words.indices.contains(phrase) else { return }
        tap(phrase)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { field.flatMap { phrase(at: touch.location(in: $0)) } != nil }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        !(other is UILongPressGestureRecognizer || other is UIPanGestureRecognizer)
    }
}
