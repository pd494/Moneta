import SwiftUI

struct ReadyButton: View {
    let title: String
    let ready: Bool
    let tone: Tone
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .pill(ready ? tone.onFaint : Color.muted, fill: ready ? tone.faint : .clear)
                .overlay { Capsule().strokeBorder(Color.rowOff, lineWidth: ready ? 0 : 1.5) }
                .contentShape(.rect.inset(by: -5))
        }
        .buttonStyle(PressStyle())
        .disabled(!ready)
        .animation(.fade, value: ready)
        .hotReload()
    }
}
