import SwiftUI

struct ContentView: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var signedIn = moneta.backend.launchedSignedIn
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if signedIn || EventStore.fixture != nil {
                CalendarScreen()
                    .task { await widgetFeed.follow() }
                    .onChange(of: phase, initial: true) { _, phase in
                        if phase == .active { todoStore.addShared() } else { widgetFeed.save() }
                        if phase == .background { siriIndex.update() }
                    }
            } else {
                SignInScreen()
            }
        }
        .preferredColorScheme(appearance.scheme)
        .animation(.settle, value: signedIn)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: popups.followKeyboard)
        .onChange(of: dynamicTypeSize) { textSize.update() }
        .task {
            guard EventStore.fixture == nil else { return }
            for await value in await moneta.backend.signedInChanges() {
                signedIn = value
                Task { await moneta.backend.finishSignOuts() }
                guard value else {
                    forgetEverything()
                    continue
                }
                eventStore.readUnsent()
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        .hotReload()
    }
}
