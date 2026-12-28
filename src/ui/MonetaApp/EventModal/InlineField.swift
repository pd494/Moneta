import SwiftUI

struct InlineField: View {
    @Binding var text: String
    let prompt: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let field: EventEditor.Field
    var autofocus = true

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).font(.row).foregroundStyle(Color.muted), axis: .vertical)
            .focused(focus, equals: field)
            .typed(in: .rowValue, tint: accent)
            .frame(minHeight: 24)
            .onAppear { if autofocus { focus.wrappedValue = field } }
            .hotReload()
    }
}

extension View {
    func typed(in font: Font, tint: Color) -> some View { self.font(font).foregroundStyle(Color.cardInk).tint(tint) }

    func onReturn(in text: Binding<String>, perform: @escaping (String) -> Void) -> some View {
        onChange(of: text.wrappedValue) { _, typed in
            guard typed.contains("\n") else { return }
            let clean = typed.replacingOccurrences(of: "\n", with: "")
            text.wrappedValue = clean
            Task { perform(clean) }
        }
    }
}
