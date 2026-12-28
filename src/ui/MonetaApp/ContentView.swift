import SwiftUI

struct ContentView: View {
    @State private var signedIn = moneta.backend.launchedSignedIn

    var body: some View {
        Group {
            if signedIn || EventStore.fixture != nil {
                CalendarScreen()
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
                if value { UIApplication.shared.registerForRemoteNotifications() }
                guard !value else { continue }
                eventStore.clear()
                eventAlerts.clear()
                calendarStore.clear()
                todoStore.clear()
                contactBook.clear()
                UserDefaults.standard.removeObject(forKey: SearchScreen.recentKey)
            }
        }
        .hotReload()
    }
}
