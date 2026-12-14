import SwiftUI

struct EventPill: View {
    private static let tall: CGFloat = 40
    private static let top: CGFloat = 5

    let title: String
    let tone: Tone
    let duration: String

    private var label: String { title.isEmpty ? "(No title)" : title }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let narrow = proxy.size.width < 80
            HStack(spacing: 0) {
                tone.bar(height, slot: narrow ? 4 : Grid.bar)
                if narrow {
                    Text(label)
                        .font(.allo(11, weight: 600))
                        .foregroundStyle(tone.ink)
                        .padding(.top, min(3, height * 0.1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if height >= Self.tall {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label)
                            .font(.allo(12, weight: 600))
                            .foregroundStyle(tone.ink)
                        Text(duration)
                            .font(.allo(11, weight: 500))
                            .foregroundStyle(tone.ink.opacity(0.6))
                            .lineLimit(1)
                    }
                    .padding(.top, Self.top)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    Text(label)
                        .font(.allo(12, weight: 600))
                        .foregroundStyle(tone.ink)
                        .lineLimit(1)
                    tone.length(duration)
                }
            }
            .padding(.leading, Grid.edge)
            .padding(.trailing, narrow ? Grid.edge : Grid.trail)
            .frame(width: proxy.size.width, height: height, alignment: .leading)
            .background(tone.fill, in: .rect(cornerRadius: min(8, height / 4), style: .continuous))
            .clipped()
        }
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

    func bar(_ height: CGFloat, slot: CGFloat = Grid.bar) -> some View {
        Capsule()
            .fill(faint)
            .frame(width: 2.25, height: barHeight(height))
            .frame(width: slot, alignment: .leading)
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
