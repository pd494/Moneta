import SwiftUI

struct CopyText: UIViewRepresentable {
    private static let detector: NSDataDetector? = {
        let kinds: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address]
        return try? NSDataDetector(types: kinds.rawValue)
    }()

    let text: String
    let font: UIFont
    let accent: Color
    var struck = false
    var lines = 0
    var shortLinks = false
    var heading: UIFont?

    func makeCoordinator() -> NSMutableAttributedString { NSMutableAttributedString() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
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
        if let heading {
            let spacing = NSMutableParagraphStyle()
            spacing.paragraphSpacing = 4
            let first = (text as NSString).lineRange(for: NSRange(location: 0, length: 0))
            styled.addAttributes([.font: heading, .paragraphStyle: spacing], range: first)
        }
        link(styled)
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

    private func link(_ styled: NSMutableAttributedString) {
        let found = Self.detector?.matches(in: styled.string, range: NSRange(location: 0, length: styled.length)) ?? []
        for match in found.reversed() {
            guard let url = target(of: match, in: styled.string) else { continue }
            styled.addAttribute(.link, value: url, range: match.range)
            if shortLinks, match.resultType == .link, let host = url.host() {
                styled.replaceCharacters(in: match.range, with: host)
            }
        }
    }

    private func target(of match: NSTextCheckingResult, in text: String) -> URL? {
        switch match.resultType {
        case .link:
            return match.url
        case .phoneNumber:
            guard let number = match.phoneNumber else { return nil }
            return URL(string: "tel:" + number.filter { $0.isASCII && ($0.isNumber || "+*#,;".contains($0)) }.replacing("#", with: "%23"))
        case .address:
            let place = (text as NSString).substring(with: match.range)
            return URL(string: "https://maps.apple.com/")?.appending(queryItems: [URLQueryItem(name: "q", value: place)])
        default:
            return nil
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        if proposal.width == 0 { return CGSize(width: 0, height: ceil(font.lineHeight)) }
        let width = proposal.width ?? .infinity
        let fit = uiView.sizeThatFits(CGSize(width: min(width, .greatestFiniteMagnitude), height: .greatestFiniteMagnitude))
        return CGSize(width: min(ceil(fit.width), width), height: ceil(fit.height))
    }
}
