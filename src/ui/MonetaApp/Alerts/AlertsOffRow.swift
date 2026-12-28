import SwiftUI

struct AlertsOffRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(URL(string: UIApplication.openNotificationSettingsURLString)!) } label: {
            HStack(spacing: 8) {
                Text("Notifications are off. \(Text("Turn on in Settings").font(.text(14, weight: 600)).foregroundStyle(Color.cardInk))")
                    .font(.text(14, weight: 400))
                    .foregroundStyle(Color.muted)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.symbol(12, weight: .bold))
                    .foregroundStyle(Color.soft)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) { Hairline().padding(.horizontal, 6) }
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .hotReload()
    }
}
