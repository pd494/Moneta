import SwiftUI

final class NewPill: UIView {
    private static let overshoot = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)

    init(tone: Tone) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor(tone.faint)
        layer.cornerRadius = 6
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor(tone.faint).cgColor
        shadow(opacity: 0.45, radius: 14, y: 10)
        addBar(UIColor(tone.onFaint))
        addLabel(UIColor(tone.onFaint))
    }

    required init?(coder: NSCoder) { nil }

    func settle() {
        transform = .identity
        if !UIAccessibility.isReduceMotionEnabled {
            let settle = CAKeyframeAnimation(keyPath: "transform.scale")
            settle.values = [TimeGrid.lift, 0.97, 1]
            settle.keyTimes = [0, 0.45, 1]
            settle.timingFunctions = [Self.overshoot, Self.overshoot]
            settle.duration = 0.5
            layer.add(settle, forKey: "settle")
        }
        shadow(opacity: 0.33, radius: 9, y: 6)
    }

    private func shadow(opacity: Float, radius: CGFloat, y: CGFloat) {
        layer.shadowOpacity = opacity
        layer.shadowRadius = radius
        layer.shadowOffset = CGSize(width: 0, height: y)
    }

    private func addBar(_ color: UIColor) {
        let bar = UIView(frame: CGRect(x: 3, y: 3, width: 2.5, height: WeekRow.bar - 6))
        bar.backgroundColor = color.withAlphaComponent(0.7)
        bar.layer.cornerRadius = 1.25
        bar.autoresizingMask = [.flexibleHeight]
        addSubview(bar)
    }

    private func addLabel(_ color: UIColor) {
        let label = UILabel(frame: CGRect(x: 9, y: 0, width: 200, height: WeekRow.bar))
        label.text = "New event"
        label.font = .allo(11, weight: 650)
        label.textColor = color
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let clip = UIView(frame: bounds)
        clip.clipsToBounds = true
        clip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clip.addSubview(label)
        addSubview(clip)
    }
}
