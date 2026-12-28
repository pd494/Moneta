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

    /// Only a build made by `src/ui/HotReload/phone.ts` contains this framework.
    static func listen() {
        guard let folder = Bundle.main.privateFrameworksPath,
              let image = dlopen(folder + "/PhoneReload.framework/PhoneReload", RTLD_NOW),
              let start = dlsym(image, "phonereload_start") else { return }
        unsafeBitCast(start, to: (@convention(c) () -> Void).self)()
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
