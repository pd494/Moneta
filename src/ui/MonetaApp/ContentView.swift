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
                    .onChange(of: phase) { _, phase in if phase != .active { widgetFeed.save() } }
            } else {
                SignInScreen()
            }
        }
        .preferredColorScheme(appearance.scheme)
        .animation(.spring(duration: 0.4), value: signedIn)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: popups.followKeyboard)
        .onChange(of: dynamicTypeSize) { textSize.update() }
        .task {
            guard EventStore.fixture == nil else { return }
            for await value in await moneta.backend.signedInChanges() {
                signedIn = value
                Task { await moneta.backend.finishSignOuts() }
                if value {
                    eventStore.readUnsent()
                    continue
                }
                eventStore.clear()
                eventAlerts.clear()
                calendarStore.clear()
                todoStore.clear()
                contactBook.clear()
                accountStore.clear()
                widgetFeed.clear()
                popups.dismiss()
                UserDefaults.standard.removeObject(forKey: SearchScreen.recentKey)
            }
        }
        .hotReload()
    }
}
