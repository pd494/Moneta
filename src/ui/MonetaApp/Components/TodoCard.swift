import SwiftUI

enum Source {
    case issue
    case pullRequest
    case linear

    var mark: Mark {
        switch self {
        case .issue: .issue
        case .pullRequest: .pullRequest
        case .linear: .linear
        }
    }

    var color: Color {
        switch self {
        case .issue: Color(light: 0x1A7F37, dark: 0x3FB950)
        case .pullRequest: Color(light: 0x8250DF, dark: 0xA371F7)
        case .linear: Color(light: 0x5E6AD2, dark: 0x8C95F0)
        }
    }

    var tone: Tone {
        switch self {
        case .issue: .green
        case .pullRequest, .linear: .blue
        }
    }
}

struct SourceMark: View {
    let source: Source
    var size: CGFloat = 16

    var body: some View {
        source.mark.fill(source.color, style: FillStyle(eoFill: true)).frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct TodoCard: View {
    let title: String
    let source: Source?
    let detail: String?
    let duration: String
    let done: Bool
    let block: Bool
    let size: CGSize
    let toggle: () -> Void

    private var tone: Tone { source?.tone ?? .yellow }

    var body: some View {
        content
            .padding(.leading, block ? Grid.edge : 9.5)
            .padding(.trailing, block ? Grid.trail : 9.5)
            .padding(.vertical, block ? 0 : 8)
            .frame(width: block ? size.width : nil, height: block ? size.height : nil, alignment: .leading)
            .background(block ? tone.fill : Color.card, in: .rect(cornerRadius: block ? min(8, size.height / 4) : 11, style: .continuous))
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
            if let source {
                SourceMark(source: source, size: Grid.mark).padding(.trailing, 6)
            }
            Text(title)
                .font(.allo(12, weight: 600))
                .strikethrough(done)
                .foregroundStyle(block ? tone.ink : Color.cardInk)
            if let detail, !block {
                Text(detail)
                    .font(.allo(10.5, weight: 450))
                    .foregroundStyle(Color.muted)
                    .padding(.leading, 6)
            }
            if block {
                tone.length(duration)
            }
        }
        .animation(.easeOut(duration: 0.15)) { $0.opacity(done ? 0.5 : 1) }
        .lineLimit(1)
        .fixedSize(horizontal: !block, vertical: true)
    }
}
