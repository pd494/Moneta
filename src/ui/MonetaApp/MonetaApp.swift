import CoreText
import Moneta
import SwiftUI

let database = LocalDatabase(at: .applicationSupportDirectory.appending(path: "Moneta/moneta.sqlite"))
let server = URL(string: "https://moneta-staging.prasanthdendukuri.workers.dev")!
let moneta = Moneta(backend: server, sessionFile: nil, database: database)

@main
struct MonetaApp: App {
    @UIApplicationDelegateAdaptor private var pushes: Pushes

    init() {
        preferences.useZone()
        CTFontManagerRegisterFontsForURL(Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf")! as CFURL, .process, nil)
        eventAlerts.listen()
        liveEvents.listen()
        FinishTodo.finish = { await liveEvents.finish($0, of: $1) }
        HideLive.hide = { await liveEvents.hide() }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .backgroundTask(.appRefresh(EventAlerts.refreshID)) { await eventAlerts.refresh() }
    }
}
