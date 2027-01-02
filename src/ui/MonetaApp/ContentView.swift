import SwiftUI

struct ContentView: View {
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var signedIn = moneta.backend.launchedSignedIn
    @State private var visit = 0
    @Environment(\.scenePhase) private var phase

    private var open: Bool { signedIn || EventStore.fixture != nil }

    var body: some View {
        Group {
            if open {
                CalendarScreen()
                    .id(visit)
                    .task { if !demoMode.on { await widgetFeed.follow() } }
                    .onChange(of: phase) { _, phase in
                        if phase != .active, !demoMode.on { widgetFeed.save() }
                        if phase == .background { siriIndex.update() }
                    }
            } else {
                SignInScreen()
            }
        }
        .preferredColorScheme(appearance.scheme)
        .animation(.settle, value: open)
        .onChange(of: open) { if !open { visit += 1 } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification), perform: popups.followKeyboard)
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification), perform: startAtEnd)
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

    private func startAtEnd(_ note: Notification) {
        guard let field = note.object as? UITextView, field.hasText else { return }
        Task {
            guard field.isFirstResponder, field.selectedRange == NSRange(location: 0, length: 0) else { return }
            field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        }
    }
}
