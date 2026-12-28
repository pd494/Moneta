import SwiftUI

struct ContentView: View {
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
        .preferredColorScheme(.light)
        .animation(.spring(duration: 0.4), value: signedIn)
        .task {
            guard EventStore.fixture == nil else { return }
            for await value in await moneta.backend.signedInChanges() {
                signedIn = value
                guard !value else { continue }
                eventStore.clear()
                todoStore.clear()
                contactBook.clear()
                accountStore.clear()
                widgetFeed.clear()
            }
        }
        .hotReload()
    }
}
