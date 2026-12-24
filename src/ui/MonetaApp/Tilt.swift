import CoreMotion
import SwiftUI

@MainActor @Observable
final class Tilt {
    var value = CGSize.zero
    private let manager = CMMotionManager()
    private var rest: CGSize?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            let reading = CGSize(width: gravity.x, height: gravity.y)
            MainActor.assumeIsolated { self?.update(reading) }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        rest = nil
    }

    private func update(_ reading: CGSize) {
        let rest = self.rest ?? reading
        self.rest = CGSize(width: rest.width + (reading.width - rest.width) * 0.01, height: rest.height + (reading.height - rest.height) * 0.01)
        let next = CGSize(width: limit((reading.width - rest.width) * 3), height: limit((reading.height - rest.height) * 3))
        withAnimation(.spring(duration: 0.5, bounce: 0)) { value = next }
    }

    private func limit(_ value: CGFloat) -> CGFloat {
        min(max(value, -1), 1)
    }
}
