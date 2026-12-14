import SwiftUI

#if DEBUG
@MainActor @Observable
final class HotReload {
    static let shared = HotReload()
    var count = 0

    private init() {
        NotificationCenter.default.addObserver(forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { HotReload.shared.count += 1 }
        }
    }
}

@MainActor extension View {
    func hotReload() -> some View {
        _ = HotReload.shared.count
        return AnyView(self)
    }
}
#else
@MainActor extension View {
    func hotReload() -> Self { self }
}
#endif
