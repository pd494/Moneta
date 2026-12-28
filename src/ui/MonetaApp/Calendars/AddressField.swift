import SwiftUI

struct AddressField: View {
    let symbol: String
    let prompt: String
    @Binding var text: String
    var typing: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        Line(symbol: symbol, tint: typing.wrappedValue ? Color.violetInk : .soft) {
            TextField("", text: $text, prompt: Text(prompt).font(.row).foregroundStyle(Color.muted), axis: .vertical)
                .font(.rowValue)
                .foregroundStyle(Color.cardInk)
                .tint(Color.violet)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(typing)
                .submitLabel(.done)
                .onReturn(in: $text) { _ in submit() }
                .accessibilityLabel(prompt)
        }
        .hotReload()
    }
}
