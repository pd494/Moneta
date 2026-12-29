import Moneta
import SwiftUI

struct ProfileHeader: View {
    let account: Account

    var body: some View {
        let name = contactBook.name(of: account.guest)
        HStack(spacing: 14) {
            ProfileFace(size: 36).frame(width: SettingFact<EmptyView>.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.breakingEmails).font(.text(21, weight: 600)).foregroundStyle(Color.cardInk).accessibilityLabel(name)
                if name != account.email { Text(account.email.breakingEmails).font(.text(13, weight: 400)).foregroundStyle(Color.muted).accessibilityLabel(account.email) }
            }
            .lineLimit(textSize.isLarge ? 2 : 1)
            .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .hotReload()
    }
}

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
