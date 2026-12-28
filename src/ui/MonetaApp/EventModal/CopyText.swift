import SwiftUI

struct CopyText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let accent: Color
    var struck = false
    var lines = 0
    var shortLinks = false

    func makeCoordinator() -> NSMutableAttributedString { NSMutableAttributedString() }

    func makeUIView(context: Context) -> UITextView {
        let view = SelectableText()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = [.link, .phoneNumber, .address]
        view.accessibilityTraits = .staticText
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let solid = { (color: Color) in UIColor(cgColor: color.resolve(in: context.environment).cgColor) }
        let tint = solid(accent)
        if view.linkTextAttributes[.foregroundColor] as? UIColor != tint {
            view.tintColor = tint
            view.linkTextAttributes = [.foregroundColor: tint]
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: solid(.cardInk)]
        if struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let styled = NSMutableAttributedString(string: text, attributes: attributes)
        if shortLinks { shorten(styled) }
        if view.textContainer.maximumNumberOfLines != lines {
            view.textContainer.maximumNumberOfLines = lines
            view.textContainer.lineBreakMode = lines == 0 ? .byWordWrapping : .byTruncatingTail
            view.invalidateIntrinsicContentSize()
        }
        if !context.coordinator.isEqual(to: styled) {
            context.coordinator.setAttributedString(styled)
            view.attributedText = styled
        }
    }

    private func shorten(_ styled: NSMutableAttributedString) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        for match in detector.matches(in: styled.string, range: NSRange(location: 0, length: styled.length)).reversed() {
            guard let url = match.url, let host = url.host() else { continue }
            styled.addAttribute(.link, value: url, range: match.range)
            styled.replaceCharacters(in: match.range, with: host)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        if proposal.width == 0 { return CGSize(width: 0, height: ceil(font.lineHeight)) }
        let width = proposal.width ?? .infinity
        let fit = uiView.sizeThatFits(CGSize(width: min(width, .greatestFiniteMagnitude), height: .greatestFiniteMagnitude))
        let wraps = fit.height > font.lineHeight * 1.5 && width.isFinite
        return CGSize(width: wraps ? width : min(ceil(fit.width), width), height: ceil(fit.height))
    }
}

private final class SelectableText: UITextView {
    private var settled = CGSize.zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let fit = CGSize(width: bounds.width, height: sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height)
        guard bounds.width > 0, fit != settled else { return }
        settled = fit
        if fit.height > bounds.height + 1 { invalidateIntrinsicContentSize() }
    }
}
