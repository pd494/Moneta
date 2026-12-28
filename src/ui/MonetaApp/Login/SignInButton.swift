import SwiftUI

struct SignInButton<Icon: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon.frame(width: 16, height: 16)
                Text(title)
                    .font(.allo(17, weight: 600))
            }
            .frame(maxWidth: .infinity, minHeight: AppleButton.height)
            .foregroundStyle(Color.darkInk)
            .background(.white, in: .capsule)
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
