import SwiftUI

struct NoteRow: View {
    static let scrollTarget = "note"

    @Binding var notes: String
    let owned: Bool
    let editable: Bool
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let edit: (() -> Void) -> Void
    @State private var whole = false

    var body: some View {
        Group {
            if editable || !notes.isEmpty {
                Line(symbol: "text.alignleft") {
                    if editable { field } else { preview }
                }
                .id(Self.scrollTarget)
            } else if owned {
                AddRow(symbol: "text.alignleft", prompt: "Add a note") { edit { Task { focus.wrappedValue = .notes } } }
            }
        }
        .hotReload()
    }

    private var field: some View {
        TextField("", text: $notes, prompt: Text("Add a note").foregroundStyle(Color.hint), axis: .vertical)
            .focused(focus, equals: .notes)
            .fixedSize(horizontal: false, vertical: true)
            .font(.row)
            .foregroundStyle(Color.cardInk)
            .tint(accent)
    }

    private var preview: some View {
        HStack(alignment: .bottom, spacing: 12) {
            CopyText(text: notes, font: .allo(15, weight: 400), accent: accent, lines: whole ? 0 : lines, shortLinks: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if long {
                Button(whole ? "Less" : "More") { withAnimation(.snappy(duration: 0.22)) { whole.toggle() } }
                    .font(.allo(14, weight: 600))
                    .foregroundStyle(Color.muted)
                    .buttonStyle(PressStyle())
            }
        }
        .padding(.top, 3)
    }

    private var lines: Int { owned ? 2 : 5 }
    private var long: Bool { notes.count > lines * 40 || notes.split(separator: "\n").count > lines }
}
