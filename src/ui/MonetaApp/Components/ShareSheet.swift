import SwiftUI

@MainActor enum ShareSheet {
    static func show(_ text: String) {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(UIActivityViewController(activityItems: [text], applicationActivities: nil), animated: true)
    }
}

struct ShareButtons: View {
    let title: String
    let text: String?
    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        HStack(spacing: 12) {
            Button(action: copy) {
                Text("Copy").pill(text == nil ? .muted : .chipInk).frame(minHeight: 50).contentShape(.rect)
            }
            Button { ShareSheet.show(text ?? "") } label: {
                Text(title)
                    .font(.text(16, weight: 600))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(text == nil ? Color.muted : .white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(text == nil ? .clear : Color.violet, in: .capsule)
                    .overlay { Capsule().strokeBorder(Color.rowOff, lineWidth: text == nil ? 1.5 : 0) }
                    .contentShape(.capsule)
            }
        }
        .buttonStyle(PressStyle())
        .disabled(text == nil)
        .overlay(alignment: .top) {
            if copied {
                Toast(text: "Copied", shown: .seconds(2), trigger: copies) { copied = false }.offset(y: -56)
            }
        }
        .sensoryFeedback(.success, trigger: copies)
        .hotReload()
    }

    private func copy() {
        UIPasteboard.general.string = text
        copies += 1
        withAnimation(.settle) { copied = true }
    }
}
