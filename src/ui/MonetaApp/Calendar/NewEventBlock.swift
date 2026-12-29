import SwiftUI

struct NewEventBlock: View {
    let title: String
    let tone: Tone
    var detail = ""
    let size: CGSize
    let lifted: Bool
    let saved: Bool
    var chip = false
    @State private var popped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { title.isEmpty ? "New event" : title }

    var body: some View {
        EventPill(title: name, tone: tone, detail: detail, chip: chip, size: size)
            .overlay(alignment: .bottom) {
                if !saved, !chip, size.height > 40 {
                    Capsule().fill(tone.faint).frame(width: 18, height: 4).padding(.bottom, 4)
                }
            }
            .background(Color.canvas, in: .rect(cornerRadius: EventPill.radius(size.height), style: .continuous))
            .animation(.fade, value: saved)
            .scaleEffect(lifted && !reduceMotion ? TimeGrid.lift : 1)
            .animation(.follow, value: lifted)
            .scaleEffect(popped || reduceMotion ? 1 : 0.9)
            .opacity(popped ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? .fade : .follow) { popped = true }
            }
            .accessibilityElement()
            .accessibilityLabel(name)
            .hotReload()
    }
}
