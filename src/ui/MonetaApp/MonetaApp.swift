import CoreText
import Moneta
import SwiftUI

let database = LocalDatabase(at: .applicationSupportDirectory.appending(path: "Moneta/moneta.sqlite"))
let moneta = Moneta(backend: URL(string: "https://moneta-staging.prasanthdendukuri.workers.dev")!, sessionFile: nil, database: database)

@main
struct MonetaApp: App {
    init() {
        CTFontManagerRegisterFontsForURL(Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf")! as CFURL, .process, nil)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
