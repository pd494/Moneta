import SwiftUI

@MainActor @Observable final class Design: Identifiable {
    let name: String
    let count: Int
    private var local: Int
    private var overruled: Double?

    var pick: Int {
        let server = liveDesign.option(name).flatMap { $0.at == overruled ? nil : $0.pick }
        return min(max(server ?? local, 0), count - 1)
    }

    init(_ name: String, count: Int) {
        self.name = name
        self.count = count
        local = UserDefaults.standard.integer(forKey: "design.\(name)")
        overruled = UserDefaults.standard.object(forKey: "design.\(name).overruled") as? Double
    }

    func step(by change: Int) {
        local = (pick + change + count) % count
        UserDefaults.standard.set(local, forKey: "design.\(name)")
        guard let server = liveDesign.option(name) else { return }
        overruled = server.at
        UserDefaults.standard.set(server.at, forKey: "design.\(name).overruled")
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
    @State private var turn = 0

    var body: some View {
        let shown = only.map { [$0] } ?? designBoard.shown
        ZStack {
            if !shown.isEmpty { control(shown[turn % shown.count], of: shown.count) }
        }
        .animation(.easeOut(duration: 0.15), value: shown.map(\.name))
        .hotReload()
    }

    private func control(_ design: Design, of others: Int) -> some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous", design, by: -1)
            Button { turn += 1 } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 2) {
                        Text(design.name)
                        if others > 1 { Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)) }
                    }
                    .font(.allo(9, weight: 600))
                    .foregroundStyle(Color.muted)
                    Text("\(design.pick + 1) of \(design.count)").font(.allo(12, weight: 700, digits: true)).foregroundStyle(Color.cardInk)
                }
                .fixedSize()
                .frame(minWidth: 34, minHeight: 40)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .disabled(others < 2)
            .accessibilityLabel("\(design.name), \(design.pick + 1) of \(design.count)")
            .accessibilityHint(others > 1 ? "Shows the next choice" : "")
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
                .foregroundStyle(Color.violetInk)
                .frame(width: 26, height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(label) design for \(design.name)")
    }
}
