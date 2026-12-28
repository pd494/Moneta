import SwiftUI

@MainActor @Observable final class Design: Identifiable {
    let name: String
    let count: Int
    private(set) var pick: Int

    init(_ name: String, count: Int) {
        self.name = name
        self.count = count
        pick = min(max(UserDefaults.standard.integer(forKey: "design.\(name)"), 0), count - 1)
    }

    func step(by change: Int) {
        pick = (pick + change + count) % count
        UserDefaults.standard.set(pick, forKey: "design.\(name)")
    }
}

@MainActor @Observable final class DesignBoard {
    fileprivate(set) var shown: [Design] = []
}

@MainActor let designBoard = DesignBoard()

extension View {
    func offers(_ design: Design, when visible: Bool = true) -> some View {
        onChange(of: visible, initial: true) { _, visible in
            designBoard.shown.removeAll { $0 === design }
            if visible { designBoard.shown.append(design) }
        }
        .onDisappear { designBoard.shown.removeAll { $0 === design } }
    }
}

struct DesignSwitch: View {
    var only: Design?

    var body: some View {
        VStack(spacing: 6) {
            ForEach(only.map { [$0] } ?? designBoard.shown, content: row)
        }
        .animation(.easeOut(duration: 0.15), value: designBoard.shown.map(\.name))
        .hotReload()
    }

    private func row(_ design: Design) -> some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous", design, by: -1)
            VStack(spacing: 0) {
                Text(design.name).font(.allo(9, weight: 600)).foregroundStyle(Color.muted)
                Text("\(design.pick + 1) of \(design.count)").font(.allo(12, weight: 700, digits: true)).foregroundStyle(Color.cardInk)
            }
            .fixedSize()
            .frame(minWidth: 34)
            arrow("chevron.right", "Next", design, by: 1)
        }
        .frame(height: 40)
        .glassEffect(.regular, in: .capsule)
        .transition(.opacity)
    }

    private func arrow(_ symbol: String, _ label: String, _ design: Design, by change: Int) -> some View {
        Button { withAnimation(.snappy(duration: 0.25)) { design.step(by: change) } } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.violet)
                .frame(width: 26, height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(label) design for \(design.name)")
    }
}
