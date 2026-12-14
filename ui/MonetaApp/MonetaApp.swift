import CoreText
import SwiftUI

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
