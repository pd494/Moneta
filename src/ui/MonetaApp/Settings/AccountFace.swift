import Moneta
import SwiftUI

struct AccountFace: View {
    let account: Account
    let size: CGFloat

    var body: some View {
        Face(guest: account.guest, size: size, tone: Self.tone(of: account))
            .accessibilityHidden(true)
            .hotReload()
    }

    static func tone(of account: Account) -> Tone {
        let calendars = eventStore.calendars(of: account)
        return Tone(hex: (calendars.first { $0.primary == true } ?? calendars.first)?.backgroundColor)
    }
}
