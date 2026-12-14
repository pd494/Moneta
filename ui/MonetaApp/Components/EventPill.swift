import SwiftUI

struct EventPill: View {
    let title: String
    let tone: Tone
    let duration: String
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            tone.bar(height)
            Text(title)
                .font(.allo(12, weight: 600))
                .foregroundStyle(tone.ink)
            tone.length(duration)
        }
        .lineLimit(1)
        .padding(.leading, Grid.edge)
        .padding(.trailing, Grid.trail)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(tone.fill, in: .rect(cornerRadius: min(8, height / 4), style: .continuous))
        .hotReload()
    }
}

enum Tone {
    case blue
    case yellow
    case green

    var fill: Color {
        switch self {
        case .blue: Color(0xDCEBFF)
        case .yellow: Color(0xFFF0BB)
        case .green: Color(0xD6F4E3)
        }
    }

    var ink: Color {
        switch self {
        case .blue: Color(0x244E86)
        case .yellow: Color(0x79530D)
        case .green: Color(0x216549)
        }
    }

    var faint: Color {
        switch self {
        case .blue: Color(0x5496EE)
        case .yellow: Color(0xE8AA25)
        case .green: Color(0x42B780)
        }
    }

    func bar(_ height: CGFloat) -> some View {
        Capsule()
            .fill(faint)
            .frame(width: 2.25, height: barHeight(height))
            .frame(width: Grid.bar, alignment: .leading)
    }

    @MainActor func length(_ duration: String) -> some View {
        Group {
            Spacer(minLength: 4)
            Text(duration)
                .font(.allo(11, weight: 500))
                .foregroundStyle(ink.opacity(0.6))
                .fixedSize()
        }
    }
}

enum Grid {
    static let edge: CGFloat = 3
    static let mark: CGFloat = 14
    static let bar: CGFloat = 10
    static let slot: CGFloat = mark + 8
    static let trail: CGFloat = 10
}

func barHeight(_ block: CGFloat) -> CGFloat { block - 2 * min(4.5, block * 0.14) }
