import SwiftUI

struct TodoCard: View {
    let title: String
    let tone: Tone
    let duration: String
    let done: Bool
    let block: Bool
    let size: CGSize
    let toggle: () -> Void

    var body: some View {
        content
            .padding(.leading, block ? Grid.edge : 9.5)
            .padding(.trailing, block ? Grid.trail : 9.5)
            .padding(.vertical, block ? 0 : 8)
            .frame(width: block ? size.width : nil, height: block ? size.height : nil, alignment: .leading)
            .background(block ? tone.fill : Color.raised, in: .rect(cornerRadius: block ? min(8, size.height / 4) : 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.cardInk.opacity(block ? 0 : 0.18), lineWidth: 1.25)
            }
            .hotReload()
    }

    private var content: some View {
        HStack(spacing: 0) {
            if block {
                tone.bar(size.height)
            }
            Checkbox(done: done, toggle: toggle)
                .frame(width: block ? Grid.slot : 20, alignment: .leading)
            Text(title)
                .font(.allo(12, weight: 600))
                .strikethrough(done)
                .foregroundStyle(block ? tone.ink : Color.cardInk)
            if block {
                tone.length(duration)
            }
        }
        .animation(.fade) { $0.opacity(done ? 0.5 : 1) }
        .lineLimit(1)
        .fixedSize(horizontal: !block, vertical: true)
    }
}
