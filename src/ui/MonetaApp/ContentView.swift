import SwiftUI

struct ContentView: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @State private var signedIn = moneta.backend.launchedSignedIn

    var body: some View {
        Group {
            if signedIn || EventStore.fixture != nil {
                CalendarScreen()
            } else {
                SignInScreen()
            }
        }
        .preferredColorScheme(appearance.scheme)
        .animation(.spring(duration: 0.4), value: signedIn)
        .task {
            guard EventStore.fixture == nil else { return }
            for await value in await moneta.backend.signedInChanges() {
                signedIn = value
                guard !value else { continue }
                eventStore.clear()
                eventAlerts.clear()
                calendarStore.clear()
                todoStore.clear()
                contactBook.clear()
                accountStore.clear()
                UserDefaults.standard.removeObject(forKey: SearchScreen.recentKey)
            }
        }
        .hotReload()
    }
}
