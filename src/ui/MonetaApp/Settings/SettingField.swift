import SwiftUI

struct SettingField: View {
    private let title: String
    private let prompt: String
    private let saved: String
    private let keyboard: UIKeyboardType
    private let read: (String) -> String?
    private let keep: (String) -> Void
    @State private var text: String
    @FocusState private var typing: Bool

    init(title: String, prompt: String = "", saved: String, keyboard: UIKeyboardType = .default, read: @escaping (String) -> String?, keep: @escaping (String) -> Void) {
        self.title = title
        self.prompt = prompt
        self.saved = saved
        self.keyboard = keyboard
        self.read = read
        self.keep = keep
        _text = State(initialValue: saved)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.text(13, weight: 400)).foregroundStyle(Color.muted).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Color.muted), axis: .vertical)
                .typed(in: .row, tint: .violet)
                .focused($typing)
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .URL ? .never : nil)
                .autocorrectionDisabled(keyboard == .URL)
                .submitLabel(.done)
                .onReturn(in: $text) { _ in typing = false }
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingRow()
        .contentShape(.rect)
        .onTapGesture { typing = true }
        .onChange(of: typing) { if !typing { commit() } }
        .onChange(of: saved) { if !typing { text = saved } }
        .onDisappear(perform: commit)
        .hotReload()
    }

    private func commit() {
        text = read(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? saved
        if text != saved { keep(text) }
    }
}
