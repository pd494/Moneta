import SwiftUI

@MainActor @Observable final class Design {
    #if DEBUG
    static let isOffered = true
    #else
    static let isOffered = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    #endif

    let title: String
    let names: [String]
    private var saved: Int
    var pick: Int { Self.isOffered ? saved : 0 }
    var name: String { names[pick] }

    init(_ title: String, names: [String]) {
        self.title = title
        self.names = names
        saved = min(max(UserDefaults.standard.integer(forKey: "design.\(title)"), 0), names.count - 1)
    }

    func next() {
        saved = (saved + 1) % names.count
        UserDefaults.standard.set(saved, forKey: "design.\(title)")
    }
}

struct DesignArrow: View {
    private static let named = Duration.seconds(1.5)

    let design: Design
    @State private var taps = 0
    @State private var named = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if Design.isOffered {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { design.next() }
                taps += 1
            } label: {
                HStack(spacing: 4) {
                    if named { Text(design.name).font(.text(13, weight: 500)).lineLimit(1).fixedSize().transition(.opacity) }
                    Image(systemName: "chevron.right").font(.symbol(12, weight: .semibold))
                }
                .foregroundStyle(Color.hint)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Next \(design.title) design")
            .accessibilityValue(design.name)
            .task(id: taps) {
                guard taps > 0 else { return }
                withAnimation(.easeOut(duration: 0.15)) { named = true }
                try? await Task.sleep(for: Self.named)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.2)) { named = false } }
            }
        }
    }
}
