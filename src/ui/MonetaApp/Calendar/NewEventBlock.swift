import SwiftUI

struct NewEventBlock: View {
    let title: String
    let tone: Tone
    var detail = ""
    let size: CGSize
    let saved: Bool
    var chip = false
    @State private var shown = false

    private var name: String { title.isEmpty ? "New event" : title }

    var body: some View {
        EventPill(title: name, tone: tone, detail: detail, chip: chip, steady: true, size: size)
            .overlay(alignment: .bottom) {
                if !saved, !chip, size.height > 40 {
                    Capsule().fill(tone.faint).frame(width: 18, height: 4).padding(.bottom, 4)
                }
            }
            .background(Color.canvas, in: .rect(cornerRadius: EventPill.radius(size.height), style: .continuous))
            .animation(.fade, value: saved)
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.fade) { shown = true } }
            .accessibilityElement()
            .accessibilityLabel(name)
            .hotReload()
    }
}
