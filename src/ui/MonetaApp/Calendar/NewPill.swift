import SwiftUI

final class NewPill: UIView {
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
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.16, delay: 0, options: .curveEaseOut) { self.transform = .identity }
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
