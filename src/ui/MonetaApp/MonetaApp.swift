import CoreText
import Moneta
import SwiftUI

let moneta = Moneta(backend: URL(string: "https://moneta-staging.prasanthdendukuri.workers.dev")!, sessionFile: nil)
let database = LocalDatabase(at: .applicationSupportDirectory.appending(path: "Moneta/moneta.sqlite"))

@main
struct MonetaApp: App {
    init() {
        CTFontManagerRegisterFontsForURL(Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf")! as CFURL, .process, nil)
        eventAlerts.listen()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
