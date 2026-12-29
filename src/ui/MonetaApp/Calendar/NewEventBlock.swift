import SwiftUI

struct DraggedBlock: View, Animatable {
    let title: String
    let tone: Tone
    let detail: String
    let width: CGFloat
    var height: CGFloat
    var top: CGFloat
    let saved: Bool

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(height, top) }
        set { (height, top) = (newValue.first, newValue.second) }
    }

    var body: some View {
        NewEventBlock(title: title, tone: tone, detail: detail, size: CGSize(width: width, height: height), saved: saved)
            .contentShape(.rect)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { eventStore.sketchFrame = $0 }
            .offset(y: top)
            .hotReload()
    }
}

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
