import SwiftUI

struct Spring: Equatable {
    var from: Double
    var velocity: Double
    var to: Double
    var start: Date
    var response: Double
    var damping: Double

    static func rubberBand(_ value: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let over = log(value / clamped)
        return clamped * exp(over * 0.55 / (1 + 0.55 * abs(over)))
    }

    @MainActor func run(_ apply: @escaping (Double) -> Bool) {
        let end = start.addingTimeInterval(time(within: 0.0005))
        Frames.run { now in
            let done = now >= end
            return apply(done ? to : value(at: now)) && !done
        }
    }

    func value(at date: Date) -> Double {
        state(max(0, date.timeIntervalSince(start))).value
    }

    func time(within distance: Double) -> Double {
        var t = 0.0
        while t < 4, abs(state(t).value - to) > distance || abs(state(t).velocity) > distance * 12 {
            t += 1 / 120
        }
        return t
    }

    func reach() -> Double {
        let side: Double = from > to ? 1 : -1
        var t = 0.0
        while t < 2, (state(t).value - to) * side > 0.5 {
            t += 1 / 120
        }
        return t
    }

    private func state(_ t: Double) -> (value: Double, velocity: Double) {
        let omega = 2 * .pi / response
        let a = from - to
        if damping >= 1 {
            let c = velocity + omega * a
            let decay = exp(-omega * t)
            return (to + (a + c * t) * decay, (velocity - omega * c * t) * decay)
        }
        let decay = exp(-damping * omega * t)
        let wd = omega * (1 - damping * damping).squareRoot()
        let b = (velocity + damping * omega * a) / wd
        let cosine = cos(wd * t), sine = sin(wd * t)
        let value = to + decay * (a * cosine + b * sine)
        let speed = decay * ((b * wd - damping * omega * a) * cosine - (damping * omega * b + a * wd) * sine)
        return (value, speed)
    }
}

struct Glide: Equatable {
    var x: Spring
    var y: Spring

    init(from: CGPoint, velocity: CGSize, to: CGPoint, response: Double, damping: Double, start: Date = .now) {
        x = Spring(from: from.x, velocity: velocity.width, to: to.x, start: start, response: response, damping: damping)
        y = Spring(from: from.y, velocity: velocity.height, to: to.y, start: start, response: response, damping: damping)
    }

    func point(at date: Date) -> CGPoint {
        CGPoint(x: x.value(at: date), y: y.value(at: date))
    }

    var settled: Date {
        x.start.addingTimeInterval(max(x.time(within: 0.3), y.time(within: 0.3)))
    }

    var landing: Date {
        abs(y.from - y.to) > abs(x.from - x.to) ? y.start.addingTimeInterval(y.reach()) : x.start.addingTimeInterval(max(x.time(within: 2), y.time(within: 2)))
    }
}

@MainActor private final class Frames: NSObject {
    private let step: (Date) -> Bool

    private init(_ step: @escaping (Date) -> Bool) {
        self.step = step
    }

    static func run(_ step: @escaping (Date) -> Bool) {
        let link = CADisplayLink(target: Frames(step), selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        if !step(.now) { link.invalidate() }
    }
}
