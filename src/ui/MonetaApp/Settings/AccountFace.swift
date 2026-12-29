import Moneta
import SwiftUI

struct AccountFace: View {
    let account: Account
    let size: CGFloat

    var body: some View {
        let calendars = eventStore.calendars(of: account)
        Face(guest: account.guest, size: size, tone: Tone(hex: (calendars.first { $0.primary == true } ?? calendars.first)?.backgroundColor))
            .accessibilityHidden(true)
            .hotReload()
    }
}
