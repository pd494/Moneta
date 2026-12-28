import SwiftUI

struct AppleAccount: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "apple.logo").font(.symbol(18, weight: .medium)).foregroundStyle(Color.cardInk).frame(width: 36)
            Text("Using Sign in with Apple").font(.row).foregroundStyle(Color.cardInk)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
        .hotReload()
    }
}
