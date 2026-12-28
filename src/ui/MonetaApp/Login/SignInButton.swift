import SwiftUI

struct SignInButton<Icon: View>: View {
    let title: String
    let primary: Bool
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                icon.frame(width: 16, height: 16)
                Text(title)
                    .font(.allo(14, weight: 600))
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .foregroundStyle(primary ? Color.cardInk : .white)
            .background(primary ? Color.white : Color.cardInk, in: .capsule)
        }
        .buttonStyle(PressStyle())
        .hotReload()
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(configuration.isPressed ? .spring(duration: 0.12) : .spring(duration: 0.32, bounce: 0.3), value: configuration.isPressed)
            .sensoryFeedback(.selection, trigger: configuration.isPressed) { _, pressed in pressed }
    }
}
