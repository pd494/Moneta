import SwiftUI

struct InlineField: View {
    @Binding var text: String
    let prompt: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let field: EventEditor.Field
    var lines: ClosedRange<Int> = 1...1

    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Color.hint), axis: lines.upperBound > 1 ? .vertical : .horizontal)
            .lineLimit(lines)
            .focused(focus, equals: field)
            .font(.allo(15, weight: 500))
            .foregroundStyle(Color.cardInk)
            .tint(accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.chipFill, in: .rect(cornerRadius: 12, style: .continuous))
            .onAppear { focus.wrappedValue = field }
            .hotReload()
    }
}
