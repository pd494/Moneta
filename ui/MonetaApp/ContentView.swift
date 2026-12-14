import SwiftUI

struct ContentView: View {
    @State private var signedIn = false

    var body: some View {
        Group {
            if signedIn {
                CalendarScreen()
            } else {
                SignInScreen { signedIn = true }
            }
        }
        .animation(.spring(duration: 0.4), value: signedIn)
        .hotReload()
    }
}
