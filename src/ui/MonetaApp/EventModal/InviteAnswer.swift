import Moneta
import SwiftUI

struct InviteAnswer: View {
    private static let choices: [(name: String, response: Event.Response)] = [("Yes", .accepted), ("No", .declined), ("Maybe", .tentative)]

    let answer: Event.Response?
    let note: String
    let accent: Color
    var focus: FocusState<EventEditor.Field?>.Binding
    let pick: (Event.Response) -> Void
    let send: (String, @escaping () -> Void) -> Void
    @State private var writing = false
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            choices
            if writing {
                field.transition(.opacity)
            } else if answer != nil, answer != .needsAction {
                sent.transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .animation(.easeOut(duration: 0.18), value: answer)
        .animation(.snappy(duration: 0.22), value: writing)
        .animation(.snappy(duration: 0.22), value: note)
        .sensoryFeedback(.selection, trigger: answer)
        .onChange(of: focus.wrappedValue) { _, field in if field != .reply, typed == note { writing = false } }
        .hotReload()
    }

    private var choices: some View {
        HStack(spacing: 8) {
            Text("Going?")
                .font(.rowValue)
                .foregroundStyle(Color.cardInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Self.choices, id: \.response) { choice in
                let on = answer == choice.response
                Button { pick(choice.response) } label: {
                    Text(choice.name)
                        .pill(on ? Color.card : Color.chipInk, fill: on ? Color.cardInk : Color.chipFill)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your answer")
    }

    private var sent: some View {
        Button {
            draft = note
            writing = true
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "text.bubble").font(.system(size: 13, weight: .bold))
                if !note.isEmpty {
                    Text(note)
                        .font(.allo(14, weight: 400))
                        .foregroundStyle(Color.cardInk)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(note.isEmpty ? "Add a note" : "Edit")
            }
            .font(.allo(14, weight: 600))
            .foregroundStyle(Color.muted)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(note.isEmpty ? "Add a note" : "Your note, \(note)")
        .accessibilityHint(note.isEmpty ? "" : "Edits the note")
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            InlineField(text: $draft, prompt: "Everyone invited can see it", accent: accent, focus: focus, field: .reply)
                .lineLimit(1...4)
                .padding(.vertical, 10)
            Button { send(typed) { writing = false } } label: {
                Image(systemName: "arrow.up")
                    .pill(typed == note ? Color.hint : Color.card, fill: typed == note ? Color.chipFill : Color.cardInk)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .disabled(typed == note)
            .accessibilityLabel("Send note")
        }
    }

    private var typed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
}
