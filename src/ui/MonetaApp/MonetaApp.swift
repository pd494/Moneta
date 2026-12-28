import CoreText
import Moneta
import SwiftUI

let database = LocalDatabase(at: .applicationSupportDirectory.appending(path: "Moneta/moneta.sqlite"))
let moneta = Moneta(backend: URL(string: "https://moneta-staging.prasanthdendukuri.workers.dev")!, sessionFile: nil, database: database)

@main
struct MonetaApp: App {
    @UIApplicationDelegateAdaptor private var pushes: Pushes

    init() {
        #if DEBUG
        HotReload.listen()
        #endif
        preferences.useZone()
        CTFontManagerRegisterFontsForURL(Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf")! as CFURL, .process, nil)
        eventAlerts.listen()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .backgroundTask(.appRefresh(EventAlerts.refreshID)) { await eventAlerts.refresh() }
    }
}
