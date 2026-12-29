import SwiftUI

final class NewPill: UIView {
    private static let overshoot = CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)

    init(tone: Tone) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor(tone.block)
        layer.cornerRadius = MonthPill.radius
        layer.cornerCurve = .continuous
        addBar(tone)
        addLabel(tone)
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
    }

    private func addBar(_ tone: Tone) {
        let bar = UIView(frame: CGRect(x: MonthPill.barEdge, y: 3, width: Tone.barWidth, height: WeekRow.bar - 6))
        bar.backgroundColor = UIColor(tone.faint)
        bar.layer.cornerRadius = Tone.barWidth / 2
        bar.autoresizingMask = [.flexibleHeight]
        addSubview(bar)
    }

    private func addLabel(_ tone: Tone) {
        let label = UILabel(frame: CGRect(x: MonthPill.lead, y: 0, width: 200, height: WeekRow.bar))
        label.text = "New event"
        label.font = MonthPill.title
        label.textColor = UIColor(tone.ink)
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let clip = UIView(frame: bounds)
        clip.clipsToBounds = true
        clip.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        clip.addSubview(label)
        addSubview(clip)
    }
}
