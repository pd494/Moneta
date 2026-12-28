import SwiftUI

struct TodoPrivacy: View {
    private enum Code {
        case loading, shown(String), missing
    }

    private static let clearsAfter: TimeInterval = 120

    @State private var code = Code.loading
    @State private var copies = 0

    var body: some View {
        Group {
            SettingCard {
                Text("Only your devices can read your to-dos. They are encrypted before they leave your phone, so nobody else can open them, not even the people who make Moneta.")
                    .font(.row)
                    .foregroundStyle(Color.cardInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
            SettingCard("Recovery code", footer: "New devices get the key from iCloud Keychain. Keep this code somewhere safe too. If you lose every device and the code, your to-dos can't be brought back.") {
                switch code {
                case .loading: ProgressView().frame(maxWidth: .infinity, minHeight: 96)
                case .shown(let code): shown(code)
                case .missing: missing
                }
            }
        }
        .animation(.fade, value: copies)
        .task { await load() }
        .hotReload()
    }

    private func shown(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.lines(of: code))
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.cardInk)
                .lineSpacing(6)
                .textSelection(.enabled)
                .privacySensitive()
                .accessibilityLabel("Recovery code")
                .accessibilityValue(code.map(String.init).joined(separator: " "))
            Button { copy(code) } label: { Text(copies == 0 ? "Copy" : "Copied").pill(.violetInk) }
                .buttonStyle(PressStyle())
                .sensoryFeedback(.success, trigger: copies)
        }
        .padding(16)
    }

    private var missing: some View {
        HStack {
            Text("Couldn't load the code.").font(.row).foregroundStyle(Color.muted)
            Spacer(minLength: 8)
            Button { Task { await load() } } label: { Text("Try again").pill(.violetInk) }.buttonStyle(PressStyle())
        }
        .settingRow()
    }

    private static func lines(of code: String) -> String {
        let groups = code.split(separator: "-")
        let half = groups.count / 2
        return groups.prefix(half).joined(separator: "-") + "-\n" + groups.dropFirst(half).joined(separator: "-")
    }

    private func load() async {
        code = .loading
        guard let found = try? await todoStore.recoveryCode() else { return code = .missing }
        code = .shown(found)
    }

    private func copy(_ code: String) {
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: code]], options: [.localOnly: true, .expirationDate: Date.now + Self.clearsAfter])
        copies += 1
    }
}
